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

/// Non-blocking, 150ms-timeout-protected actor that lazily indexes sub-menu items of status bar extras.
actor AXSubMenuIndexer {
    private var actionElementsByNodeID: [String: AXElementBox] = [:]
    private(set) var cachedNodes: [SubMenuActionNode] = []
    private var lastIndexDate: Date = .distantPast

    func refreshIfStale(
        targets: [AXSubMenuIndexTarget],
        force: Bool = false
    ) async -> [SubMenuActionNode] {
        guard AXIsProcessTrusted() else {
            cachedNodes = []
            actionElementsByNodeID = [:]
            return []
        }

        if !force && Date().timeIntervalSince(lastIndexDate) < 45 && !cachedNodes.isEmpty {
            return cachedNodes
        }

        var collected: [SubMenuActionNode] = []
        var newMap: [String: AXElementBox] = [:]

        for target in targets {
            let item = target.item
            let root = target.box.element
            // 150ms IPC timeout prevents frozen third-party apps from hanging Douhua Bar.
            AXUIElementSetMessagingTimeout(root, 0.15)
            crawlChildren(
                element: root,
                itemCanonicalID: item.key.canonicalID,
                ownerName: item.ownerName,
                path: [item.displayName],
                depth: 0,
                maxDepth: 3,
                output: &collected,
                handleMap: &newMap
            )
        }

        cachedNodes = collected
        actionElementsByNodeID = newMap
        lastIndexDate = Date()
        return collected
    }

    func performAction(nodeID: String) -> Bool {
        guard let box = actionElementsByNodeID[nodeID] else { return false }
        AXUIElementSetMessagingTimeout(box.element, 0.15)
        let err = AXUIElementPerformAction(box.element, kAXPressAction as CFString)
        return err == .success
    }

    private func crawlChildren(
        element: AXUIElement,
        itemCanonicalID: String,
        ownerName: String,
        path: [String],
        depth: Int,
        maxDepth: Int,
        output: inout [SubMenuActionNode],
        handleMap: inout [String: AXElementBox]
    ) {
        guard depth < maxDepth, output.count < 800 else { return }

        var childrenRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef)
        guard status == .success, let children = childrenRef as? [AXUIElement] else { return }

        for child in children {
            AXUIElementSetMessagingTimeout(child, 0.15)
            let role = copyString(child, attr: kAXRoleAttribute as CFString) ?? ""

            if role == (kAXMenuRole as String) {
                crawlChildren(
                    element: child,
                    itemCanonicalID: itemCanonicalID,
                    ownerName: ownerName,
                    path: path,
                    depth: depth,
                    maxDepth: maxDepth,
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
