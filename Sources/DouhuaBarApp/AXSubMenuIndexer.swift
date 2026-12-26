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

/// Non-blocking, 150ms-timeout-protected indexer running blocking AX IPC on a dedicated serial queue
/// (never stalling Swift's cooperative thread pool when a third-party app hangs).
final class AXSubMenuIndexer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.douhuabar.ax.submenu", qos: .utility)
    private var actionElementsByNodeID: [String: AXElementBox] = [:]
    private var cachedNodes: [SubMenuActionNode] = []
    private var lastIndexDate: Date = .distantPast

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
                    continuation.resume(returning: [])
                    return
                }

                if !force && Date().timeIntervalSince(self.lastIndexDate) < 45 && !self.cachedNodes.isEmpty {
                    continuation.resume(returning: self.cachedNodes)
                    return
                }

                var collected: [SubMenuActionNode] = []
                var newMap: [String: AXElementBox] = [:]
                var visited: [AXUIElement] = []

                for target in targets {
                    let item = target.item
                    let root = target.box.element
                    // 150ms IPC timeout prevents frozen third-party apps from hanging Douhua Bar.
                    AXUIElementSetMessagingTimeout(root, 0.15)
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
                }

                self.cachedNodes = collected
                self.actionElementsByNodeID = newMap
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
        visited: inout [AXUIElement],
        output: inout [SubMenuActionNode],
        handleMap: inout [String: AXElementBox]
    ) {
        guard depth < maxDepth, output.count < 800, visited.count < 2400 else { return }

        var childrenRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef)
        guard status == .success, let children = childrenRef as? [AXUIElement] else { return }

        for child in children {
            guard output.count < 800, visited.count < 2400 else { return }
            if visited.contains(where: { CFEqual($0, child) }) { continue }
            visited.append(child)

            AXUIElementSetMessagingTimeout(child, 0.15)
            let role = copyString(child, attr: kAXRoleAttribute as CFString) ?? ""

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
            if copyBool(child, attr: kAXEnabledAttribute as CFString) == false { continue }

            let title = (copyString(child, attr: kAXTitleAttribute as CFString) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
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
