import AppKit
import ApplicationServices
import DouhuaBarCore

/// Thread-safe Sendable wrapper for transferring AXUIElement handles across actor boundaries.
struct AXElementBox: @unchecked Sendable {
    let element: AXUIElement
}

/// Sendable snapshot pair sent from the main actor into the background sub-menu indexer.
struct AXSubMenuIndexTarget: Sendable {
    let item: MenuBarItemSnapshot
    let box: AXElementBox
}

private struct AXVisitedKey: Hashable {
    let element: AXUIElement

    static func == (lhs: AXVisitedKey, rhs: AXVisitedKey) -> Bool {
        CFEqual(lhs.element, rhs.element)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(CFHash(element))
    }
}

private struct SendableCFArray: @unchecked Sendable {
    let array: CFArray
}

/// Non-blocking, 150ms-timeout-protected indexer running blocking AX IPC on a dedicated serial queue
/// (never stalling Swift's cooperative thread pool when a third-party app hangs).
final class AXSubMenuIndexer: @unchecked Sendable {
    private static let menuChildBatchAttributes = SendableCFArray(
        array: [
            kAXRoleAttribute as CFString,
            kAXEnabledAttribute as CFString,
            kAXTitleAttribute as CFString
        ] as CFArray
    )

    private let queue = DispatchQueue(label: "com.douhuabar.ax.submenu", qos: .utility)
    private var actionElementsByNodeID: [String: AXElementBox] = [:]
    private var cachedNodes: [SubMenuActionNode] = []
    private var hasValidCache: Bool = false
    private var lastTargetSignature: [String] = []
    private var lastIndexDate: Date = .distantPast
    private var responsivenessLedger = ProcessResponsivenessLedger()

    func refreshIfStale(
        targets: [AXSubMenuIndexTarget],
        force: Bool = false
    ) async -> [SubMenuActionNode] {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: [])
                    return
                }
                guard AXIsProcessTrusted() else {
                    self.cachedNodes = []
                    self.actionElementsByNodeID = [:]
                    self.hasValidCache = false
                    self.lastTargetSignature = []
                    continuation.resume(returning: [])
                    return
                }

                let signature = targets.map { "\($0.item.pid):\($0.item.key.canonicalID)" }
                if !force
                    && self.hasValidCache
                    && self.lastTargetSignature == signature
                    && Date().timeIntervalSince(self.lastIndexDate) < 45 {
                    continuation.resume(returning: self.cachedNodes)
                    return
                }

                let now = Date()
                let livePIDs = Set(targets.map(\.item.pid))
                self.responsivenessLedger.prune(keepingLivePIDs: livePIDs)

                var collected: [SubMenuActionNode] = []
                var newMap: [String: AXElementBox] = [:]
                var visited = Set<AXVisitedKey>()
                visited.reserveCapacity(128)

                for target in targets {
                    let item = target.item
                    if WindowServerBridge.isProcessUnresponsive(pid: item.pid)
                        || self.responsivenessLedger.isInBackoff(pid: item.pid, now: now) {
                        continue
                    }
                    let root = target.box.element
                    // 150ms IPC timeout prevents frozen third-party apps from hanging Douhua Bar.
                    AXUIElementSetMessagingTimeout(root, 0.15)
                    let start = ProcessInfo.processInfo.systemUptime
                    let beforeCount = collected.count
                    self.crawlChildren(
                        element: root,
                        itemCanonicalID: item.key.canonicalID,
                        ownerName: item.ownerName,
                        path: [item.displayName],
                        depth: 0,
                        maxDepth: 5,
                        visited: &visited,
                        output: &collected,
                        handleMap: &newMap
                    )
                    let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
                    if collected.count == beforeCount && elapsedMs >= 135.0 {
                        self.responsivenessLedger.recordFailure(pid: item.pid, now: now)
                    } else if collected.count > beforeCount {
                        self.responsivenessLedger.recordSuccess(pid: item.pid)
                    }
                }

                self.cachedNodes = collected
                self.actionElementsByNodeID = newMap
                self.hasValidCache = true
                self.lastTargetSignature = signature
                self.lastIndexDate = Date()
                continuation.resume(returning: collected)
            }
        }
    }

    func performAction(nodeID: String) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let box = self.actionElementsByNodeID[nodeID] else {
                    continuation.resume(returning: false)
                    return
                }
                AXUIElementSetMessagingTimeout(box.element, 0.15)
                let err = AXUIElementPerformAction(box.element, kAXPressAction as CFString)
                continuation.resume(returning: err == .success)
            }
        }
    }

    private func crawlChildren(
        element: AXUIElement,
        itemCanonicalID: String,
        ownerName: String,
        path: [String],
        depth: Int,
        maxDepth: Int,
        visited: inout Set<AXVisitedKey>,
        output: inout [SubMenuActionNode],
        handleMap: inout [String: AXElementBox]
    ) {
        guard depth < maxDepth, output.count < 800, visited.count < 2400 else { return }

        var childrenRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef)
        guard status == .success, let children = childrenRef as? [AXUIElement] else { return }

        for child in children {
            guard output.count < 800, visited.count < 2400 else { return }
            if !visited.insert(AXVisitedKey(element: child)).inserted { continue }

            AXUIElementSetMessagingTimeout(child, 0.15)
            let attrs = readBatchedMenuChildAttributes(child)
            let role = attrs.role

            if role == (kAXMenuRole as String) {
                crawlChildren(
                    element: child,
                    itemCanonicalID: itemCanonicalID,
                    ownerName: ownerName,
                    path: path,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    visited: &visited,
                    output: &output,
                    handleMap: &handleMap
                )
                continue
            }

            guard role == (kAXMenuItemRole as String) else { continue }
            if attrs.enabled == false { continue }

            let title = attrs.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title != "-" else { continue }

            let nextPath = path + [title]
            let nodeID = "\(itemCanonicalID)::\(nextPath.joined(separator: ">"))"
            let node = SubMenuActionNode(
                id: nodeID,
                itemCanonicalID: itemCanonicalID,
                ownerName: ownerName,
                title: title,
                pathComponents: nextPath,
                depth: depth + 1
            )
            output.append(node)
            handleMap[nodeID] = AXElementBox(element: child)

            if depth + 1 < maxDepth {
                crawlChildren(
                    element: child,
                    itemCanonicalID: itemCanonicalID,
                    ownerName: ownerName,
                    path: nextPath,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    visited: &visited,
                    output: &output,
                    handleMap: &handleMap
                )
            }
        }
    }

    private func readBatchedMenuChildAttributes(_ element: AXUIElement) -> (role: String, enabled: Bool?, title: String) {
        var valuesRef: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element,
            Self.menuChildBatchAttributes.array,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &valuesRef
        )
        guard status == .success,
              let values = valuesRef,
              CFArrayGetCount(values) >= 3 else {
            return (
                role: copyString(element, attr: kAXRoleAttribute as CFString) ?? "",
                enabled: copyBool(element, attr: kAXEnabledAttribute as CFString),
                title: copyString(element, attr: kAXTitleAttribute as CFString) ?? ""
            )
        }
        func rawObject(at index: Int) -> CFTypeRef? {
            guard let ptr = CFArrayGetValueAtIndex(values, index) else { return nil }
            let raw = Unmanaged<CFTypeRef>.fromOpaque(ptr).takeUnretainedValue()
            if CFGetTypeID(raw) == CFNullGetTypeID() { return nil }
            return raw
        }
        let role: String = {
            guard let raw = rawObject(at: 0), CFGetTypeID(raw) == CFStringGetTypeID() else { return "" }
            return unsafeDowncast(raw, to: CFString.self) as String
        }()
        let enabled: Bool? = {
            guard let raw = rawObject(at: 1) else { return nil }
            if CFGetTypeID(raw) == CFBooleanGetTypeID() {
                return CFBooleanGetValue(unsafeDowncast(raw, to: CFBoolean.self))
            }
            if CFGetTypeID(raw) == CFNumberGetTypeID() {
                return (unsafeDowncast(raw, to: NSNumber.self)).boolValue
            }
            return nil
        }()
        let title: String = {
            guard let raw = rawObject(at: 2), CFGetTypeID(raw) == CFStringGetTypeID() else { return "" }
            return unsafeDowncast(raw, to: CFString.self) as String
        }()
        return (role, enabled, title)
    }

    private func copyString(_ element: AXUIElement, attr: CFString) -> String? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success else { return nil }
        return val as? String
    }

    private func copyBool(_ element: AXUIElement, attr: CFString) -> Bool? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success else { return nil }
        return val as? Bool
    }
}
