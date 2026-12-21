import AppKit
import ApplicationServices
import CoreGraphics
import DouhuaBarCore
import Darwin

private enum SkyLightMenuBarEventPoster {
    typealias SetWindowLocationFn = @convention(c) (CGEvent, CGPoint) -> Void
    typealias PostToPidFn = @convention(c) (Int32, CGEvent) -> Int32

    private static let symbols: (setWindowLocation: SetWindowLocationFn, postToPid: PostToPidFn)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let setLocPtr = dlsym(handle, "CGEventSetWindowLocation"),
              let postPidPtr = dlsym(handle, "SLEventPostToPid") else {
            return nil
        }
        return (
            unsafeBitCast(setLocPtr, to: SetWindowLocationFn.self),
            unsafeBitCast(postPidPtr, to: PostToPidFn.self)
        )
    }()

    static func resolveMenuBarAgentTarget(containing point: CGPoint) -> (pid: Int32, windowID: UInt32, frame: CGRect)? {
        guard let mbaPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier else {
            return nil
        }
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var best: (pid: Int32, windowID: UInt32, frame: CGRect)?
        for w in wins {
            guard let winPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  winPID == mbaPID,
                  let winID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  winID > 0,
                  let bDict = w[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: bDict as CFDictionary),
                  bounds.height > 0,
                  bounds.height <= 120,
                  bounds.contains(point) else {
                continue
            }
            if let current = best {
                if bounds.width > current.frame.width || (bounds.width == current.frame.width && bounds.height > current.frame.height) {
                    best = (mbaPID, winID, bounds)
                }
            } else {
                best = (mbaPID, winID, bounds)
            }
        }
        return best
    }

    @MainActor
    static func postClick(at point: CGPoint, clickKind: MenuBarClickKind, modifiers: CGEventFlags) async -> Bool {
        guard let symbols,
              let target = resolveMenuBarAgentTarget(containing: point),
              let source = CGEventSource(stateID: .hidSystemState) else {
            return false
        }

        let downType: CGEventType = (clickKind == .right) ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = (clickKind == .right) ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = (clickKind == .right) ? .right : .left
        let buttonNumber: Int64 = (clickKind == .right) ? 1 : 0

        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button) else {
            return false
        }

        down.flags = modifiers
        up.flags = modifiers
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        up.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        MenuBarReorderService.bindWindow(down, target.windowID)
        MenuBarReorderService.bindWindow(up, target.windowID)

        let localPoint = CGPoint(x: point.x - target.frame.origin.x, y: point.y - target.frame.origin.y)
        symbols.setWindowLocation(down, localPoint)
        symbols.setWindowLocation(up, localPoint)

        let optionDown = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: true) : nil
        let optionUp = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: false) : nil

        optionDown?.post(tap: .cgSessionEventTap)
        _ = symbols.postToPid(target.pid, down)
        try? await Task.sleep(for: .milliseconds(26))
        _ = symbols.postToPid(target.pid, up)
        if let optionUp {
            try? await Task.sleep(for: .milliseconds(80))
            optionUp.post(tap: .cgSessionEventTap)
        }
        return true
    }
}

enum ReorderOutcome: Equatable {
    case success
    case needsAccessibilityPermission
    case itemPinnedBySystem
    case boundsUnavailable
    case dragDidNotMove
}

@MainActor
final class MenuBarReorderService {

    func activateItem(
        _ item: MenuBarItemSnapshot,
        clickKind: MenuBarClickKind = .left,
        modifierFlags: NSEvent.ModifierFlags = [],
        defaultNewItemSection: MenuBarSection = .alwaysShown,
        catalog: MenuBarCatalogService,
        separatorEngine: StatusBarSeparatorEngine,
        currentMode: SeparatorDisplayMode,
        alreadyRevealedByCaller: Bool = false,
        allowLeftOfNotch: Bool = false,
        onTemporarilyRevealed: @escaping @MainActor (SeparatorDisplayMode) -> Void
    ) async -> Bool {
        let notchFloorX: Double = {
            let itemScreen = ScreenMenuBarBounds.isOnscreen(item.bounds)
                ? NSScreen.screens.first(where: {
                    item.bounds.midX >= Double($0.frame.minX) - 2.0 && item.bounds.midX <= Double($0.frame.maxX) + 2.0
                })
                : nil
            let screen = itemScreen ?? NSScreen.main ?? NSScreen.screens.first
            if let aux = screen?.auxiliaryTopRightArea {
                return Double(aux.minX) + 2.0
            }
            if let screen {
                return Double(screen.frame.minX) + 2.0
            }
            return 12.0
        }()

        let alreadyMaterializedOnscreen = !item.isOffscreen
            && item.bounds.width > 2
            && ScreenMenuBarBounds.isOnscreen(item.bounds)
            && (alreadyRevealedByCaller || separatorEngine.isNativeHidingActive || allowLeftOfNotch || item.bounds.x >= notchFloorX)
        let wasHiddenOrOffscreen = !alreadyMaterializedOnscreen
            && (item.isOffscreen
                || item.bounds.x < notchFloorX
                || (currentMode == .collapsed && item.section != .alwaysShown))
        var targetItem = item

        if wasHiddenOrOffscreen {
            catalog.invalidateKnownEmptyPIDs(for: Self.relatedProcessIDs(for: item))
            if separatorEngine.isNativeHidingActive {
                onTemporarilyRevealed(currentMode)
                let dummyProfile = BarProfile(name: "Temp", itemSections: [item.key.canonicalID: item.section])
                var lastMatchedMidX: Double?
                var stableCount = 0
                for _ in 0..<18 {
                    try? await Task.sleep(for: .milliseconds(45))
                    let boundaries = separatorEngine.currentBoundaries()
                    let ownIDs = separatorEngine.ownStatusWindowNumbers()
                    let refreshed = catalog.scanMenuBarItems(
                        boundaries: boundaries,
                        ownWindowNumbers: ownIDs,
                        profile: dummyProfile,
                        ignoreDividerGeometryForSavedRules: true,
                        defaultSectionForUnsaved: defaultNewItemSection
                    )
                    if let match = bestLiveMatch(for: item, in: refreshed),
                       !match.isOffscreen,
                       match.bounds.x >= notchFloorX,
                       match.bounds.width > 2 {
                        if let prev = lastMatchedMidX, abs(prev - match.bounds.midX) <= 1.5 {
                            stableCount += 1
                        } else {
                            stableCount = 0
                        }
                        lastMatchedMidX = match.bounds.midX
                        targetItem = match
                        if stableCount >= 1 {
                            break
                        }
                    }
                }
            } else {
                var revealMode: SeparatorDisplayMode = (item.section == .alwaysHidden)
                    ? .allExpandedForOrganizing
                    : .hiddenExpandedInline
                separatorEngine.applyMode(revealMode)
                onTemporarilyRevealed(currentMode)

                let dummyProfile = BarProfile(name: "Temp", itemSections: [item.key.canonicalID: item.section])
                for step in 0..<11 {
                    try? await Task.sleep(for: .milliseconds(45))

                    if step == 5 && revealMode != .allExpandedForOrganizing {
                        revealMode = .allExpandedForOrganizing
                        separatorEngine.applyMode(revealMode)
                        try? await Task.sleep(for: .milliseconds(60))
                    }

                    let boundaries = separatorEngine.currentBoundaries()
                    let ownIDs = separatorEngine.ownStatusWindowNumbers()
                    let refreshed = catalog.scanMenuBarItems(
                        boundaries: boundaries,
                        ownWindowNumbers: ownIDs,
                        profile: dummyProfile,
                        ignoreDividerGeometryForSavedRules: false,
                        defaultSectionForUnsaved: defaultNewItemSection
                    )
                    if let match = bestLiveMatch(for: item, in: refreshed),
                       !match.isOffscreen,
                       match.bounds.x >= notchFloorX,
                       match.bounds.width > 2 {
                        targetItem = match
                        break
                    }
                }
            }
        }

        let relatedPIDs = Self.relatedProcessIDs(for: targetItem)
        let wasAlreadyFrontmost = NSWorkspace.shared.frontmostApplication.map { relatedPIDs.contains($0.processIdentifier) } ?? false
        let beforeWindowIDs = Self.visibleWindowIDs(for: relatedPIDs)
        let beforePopupWindowIDs = Self.visiblePopupMenuWindowIDs()
        let axElement = catalog.axElementsBySnapshotID[targetItem.id]

        var cgFlags: CGEventFlags = []
        if modifierFlags.contains(.option) {
            cgFlags.insert(.maskAlternate)
        }
        if modifierFlags.contains(.shift) {
            cgFlags.insert(.maskShift)
        }
        if modifierFlags.contains(.command) {
            cgFlags.insert(.maskCommand)
        }
        if clickKind == .left && modifierFlags.contains(.control) {
            cgFlags.insert(.maskControl)
        }

        // Refresh live window bounds directly from WindowServer (Ice pattern) so we never click stale coordinates.
        let liveBounds: CGRect? = targetItem.windowID > 0 ? Self.liveWindowBounds(for: targetItem.windowID) : nil
        let effectiveRect: CodableRect = liveBounds.map { CodableRect($0) } ?? targetItem.bounds
        let hasLiveOnscreenBounds = (!targetItem.isOffscreen || liveBounds != nil) && ScreenMenuBarBounds.isOnscreen(effectiveRect)
        let center = CGPoint(x: effectiveRect.midX, y: effectiveRect.midY)
        let holdMs = AppCompatibilityRegistry.cursorHoldAfterClickUpMs(bundleID: targetItem.bundleIdentifier)
        let allowPIDFallback = !AppCompatibilityRegistry.skipPIDClickFallback(bundleID: targetItem.bundleIdentifier)

        let shouldVerifyAndRetryAfterReveal = alreadyRevealedByCaller || wasHiddenOrOffscreen

        if clickKind == .right {
            if hasLiveOnscreenBounds {
                await performHIDClick(at: center, clickKind: .right, modifiers: cgFlags, holdAfterUpMs: holdMs)
                if shouldVerifyAndRetryAfterReveal {
                    try? await Task.sleep(for: .milliseconds(150))
                    if !didItemRespondVisually(
                        relatedPIDs: relatedPIDs,
                        wasAlreadyFrontmost: wasAlreadyFrontmost,
                        beforeWindowIDs: beforeWindowIDs,
                        beforePopupWindowIDs: beforePopupWindowIDs,
                        axElement: axElement
                    ) {
                        try? await Task.sleep(for: .milliseconds(320))
                        if !didItemRespondVisually(
                            relatedPIDs: relatedPIDs,
                            wasAlreadyFrontmost: wasAlreadyFrontmost,
                            beforeWindowIDs: beforeWindowIDs,
                            beforePopupWindowIDs: beforePopupWindowIDs,
                            axElement: axElement
                        ) {
                            let refreshed = refreshedLiveTarget(
                                for: targetItem,
                                fallbackCenter: center,
                                fallbackAXElement: axElement,
                                catalog: catalog,
                                separatorEngine: separatorEngine,
                                defaultNewItemSection: defaultNewItemSection
                            )
                            await performHIDClick(at: refreshed.center, clickKind: .right, modifiers: cgFlags, holdAfterUpMs: holdMs)
                            try? await Task.sleep(for: .milliseconds(150))
                            let activeAX = refreshed.axElement ?? axElement
                            if !didItemRespondVisually(
                                relatedPIDs: relatedPIDs,
                                wasAlreadyFrontmost: wasAlreadyFrontmost,
                                beforeWindowIDs: beforeWindowIDs,
                                beforePopupWindowIDs: beforePopupWindowIDs,
                                axElement: activeAX
                            ), let activeAX {
                                AXUIElementSetMessagingTimeout(activeAX, 0.25)
                                var actionsRef: CFArray?
                                let actionNames = (AXUIElementCopyActionNames(activeAX, &actionsRef) == .success)
                                    ? (actionsRef as? [String] ?? [])
                                    : []
                                if actionNames.contains("AXShowMenu") {
                                    _ = AXUIElementPerformAction(activeAX, "AXShowMenu" as CFString)
                                }
                            }
                        }
                    }
                }
                return true
            }

            if allowPIDFallback,
               targetItem.windowID > 0,
               targetItem.pid > 0 {
                await performPIDClick(pid: targetItem.pid, windowID: targetItem.windowID, clickKind: .right, modifiers: cgFlags)
                try? await Task.sleep(for: .milliseconds(140))
                if didItemRespondVisually(
                    relatedPIDs: relatedPIDs,
                    wasAlreadyFrontmost: wasAlreadyFrontmost,
                    beforeWindowIDs: beforeWindowIDs,
                    beforePopupWindowIDs: beforePopupWindowIDs,
                    axElement: axElement
                ) {
                    return true
                }
            }

            if let axElement {
                AXUIElementSetMessagingTimeout(axElement, 0.25)
                var actionsRef: CFArray?
                let actionNames = (AXUIElementCopyActionNames(axElement, &actionsRef) == .success)
                    ? (actionsRef as? [String] ?? [])
                    : []
                if actionNames.contains("AXShowMenu") {
                    if AXUIElementPerformAction(axElement, "AXShowMenu" as CFString) == .success {
                        try? await Task.sleep(for: .milliseconds(140))
                        if didItemRespondVisually(
                            relatedPIDs: relatedPIDs,
                            wasAlreadyFrontmost: wasAlreadyFrontmost,
                            beforeWindowIDs: beforeWindowIDs,
                            beforePopupWindowIDs: beforePopupWindowIDs,
                            axElement: axElement
                        ) {
                            return true
                        }
                    }
                }
            }

            return false
        }

        if hasLiveOnscreenBounds {
            await performHIDClick(at: center, clickKind: .left, modifiers: cgFlags, holdAfterUpMs: holdMs)
            if shouldVerifyAndRetryAfterReveal {
                try? await Task.sleep(for: .milliseconds(150))
                if !didItemRespondVisually(
                    relatedPIDs: relatedPIDs,
                    wasAlreadyFrontmost: wasAlreadyFrontmost,
                    beforeWindowIDs: beforeWindowIDs,
                    beforePopupWindowIDs: beforePopupWindowIDs,
                    axElement: axElement
                ) {
                    try? await Task.sleep(for: .milliseconds(320))
                    if !didItemRespondVisually(
                        relatedPIDs: relatedPIDs,
                        wasAlreadyFrontmost: wasAlreadyFrontmost,
                        beforeWindowIDs: beforeWindowIDs,
                        beforePopupWindowIDs: beforePopupWindowIDs,
                        axElement: axElement
                    ) {
                        let refreshed = refreshedLiveTarget(
                            for: targetItem,
                            fallbackCenter: center,
                            fallbackAXElement: axElement,
                            catalog: catalog,
                            separatorEngine: separatorEngine,
                            defaultNewItemSection: defaultNewItemSection
                        )
                        await performHIDClick(at: refreshed.center, clickKind: .left, modifiers: cgFlags, holdAfterUpMs: holdMs)
                        try? await Task.sleep(for: .milliseconds(150))
                        let activeAX = refreshed.axElement ?? axElement
                        if cgFlags.isEmpty,
                           !didItemRespondVisually(
                               relatedPIDs: relatedPIDs,
                               wasAlreadyFrontmost: wasAlreadyFrontmost,
                               beforeWindowIDs: beforeWindowIDs,
                               beforePopupWindowIDs: beforePopupWindowIDs,
                               axElement: activeAX
                           ),
                           let activeAX {
                            AXUIElementSetMessagingTimeout(activeAX, 0.25)
                            var actionsRef: CFArray?
                            let actionNames = (AXUIElementCopyActionNames(activeAX, &actionsRef) == .success)
                                ? (actionsRef as? [String] ?? [])
                                : []
                            let preferredAction = actionNames.contains("AXShowMenu") ? "AXShowMenu" : kAXPressAction
                            _ = AXUIElementPerformAction(activeAX, preferredAction as CFString)
                        }
                    }
                }
            }
            return true
        }

        if let axElement, cgFlags.isEmpty {
            AXUIElementSetMessagingTimeout(axElement, 0.25)
            var actionsRef: CFArray?
            let actionNames = (AXUIElementCopyActionNames(axElement, &actionsRef) == .success)
                ? (actionsRef as? [String] ?? [])
                : []
            let preferredAction = actionNames.contains("AXShowMenu") ? "AXShowMenu" : kAXPressAction
            let err = AXUIElementPerformAction(axElement, preferredAction as CFString)
            if err == .success {
                try? await Task.sleep(for: .milliseconds(160))
                if didItemRespondVisually(
                    relatedPIDs: relatedPIDs,
                    wasAlreadyFrontmost: wasAlreadyFrontmost,
                    beforeWindowIDs: beforeWindowIDs,
                    beforePopupWindowIDs: beforePopupWindowIDs,
                    axElement: axElement
                ) {
                    return true
                }
            }
        }

        if allowPIDFallback,
           targetItem.windowID > 0,
           targetItem.pid > 0 {
            await performPIDClick(pid: targetItem.pid, windowID: targetItem.windowID, clickKind: .left, modifiers: cgFlags)
            try? await Task.sleep(for: .milliseconds(140))
            if didItemRespondVisually(
                relatedPIDs: relatedPIDs,
                wasAlreadyFrontmost: wasAlreadyFrontmost,
                beforeWindowIDs: beforeWindowIDs,
                beforePopupWindowIDs: beforePopupWindowIDs,
                axElement: axElement
            ) {
                return true
            }
        }

        if !targetItem.isSystemItem {
            if let parentPrefix = BundleIdentityMatcher.parentBundleIdentifier(for: targetItem.bundleIdentifier),
               let parentApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == parentPrefix }) {
                parentApp.unhide()
                if parentApp.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
            if targetItem.pid > 0, let runningApp = NSRunningApplication(processIdentifier: targetItem.pid) {
                runningApp.unhide()
                if runningApp.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
        }

        return false
    }

    private func refreshedLiveTarget(
        for targetItem: MenuBarItemSnapshot,
        fallbackCenter: CGPoint,
        fallbackAXElement: AXUIElement?,
        catalog: MenuBarCatalogService,
        separatorEngine: StatusBarSeparatorEngine,
        defaultNewItemSection: MenuBarSection
    ) -> (center: CGPoint, axElement: AXUIElement?) {
        if targetItem.windowID > 0, let liveRect = Self.liveWindowBounds(for: targetItem.windowID) {
            return (CGPoint(x: liveRect.midX, y: liveRect.midY), catalog.axElementsBySnapshotID[targetItem.id] ?? fallbackAXElement)
        }
        let dummyProfile = BarProfile(name: "Temp", itemSections: [targetItem.key.canonicalID: targetItem.section])
        let refreshed = catalog.scanMenuBarItems(
            boundaries: separatorEngine.currentBoundaries(),
            ownWindowNumbers: separatorEngine.ownStatusWindowNumbers(),
            profile: dummyProfile,
            ignoreDividerGeometryForSavedRules: true,
            defaultSectionForUnsaved: defaultNewItemSection
        )
        if let match = bestLiveMatch(for: targetItem, in: refreshed),
           !match.isOffscreen,
           match.bounds.width > 2,
           ScreenMenuBarBounds.isOnscreen(match.bounds) {
            return (CGPoint(x: match.bounds.midX, y: match.bounds.midY), catalog.axElementsBySnapshotID[match.id] ?? fallbackAXElement)
        }
        return (fallbackCenter, catalog.axElementsBySnapshotID[targetItem.id] ?? fallbackAXElement)
    }

    private func bestLiveMatch(for target: MenuBarItemSnapshot, in candidates: [MenuBarItemSnapshot]) -> MenuBarItemSnapshot? {
        let isTargetPIDAlive = target.pid > 0
            && (NSRunningApplication(processIdentifier: target.pid)?.isTerminated == false)
        let hasMultipleInstances = RunningAppCache.shared.orderedInstanceEntries(forBundleID: target.bundleIdentifier).count > 1
        if isTargetPIDAlive && hasMultipleInstances {
            return candidates.first(where: { $0.key.canonicalID == target.key.canonicalID && $0.pid == target.pid })
                ?? candidates.first(where: {
                    $0.bundleIdentifier.caseInsensitiveCompare(target.bundleIdentifier) == .orderedSame
                        && $0.pid == target.pid
                })
        }
        return candidates.first(where: { $0.key.canonicalID == target.key.canonicalID && $0.pid == target.pid })
            ?? candidates.first(where: { $0.key.canonicalID == target.key.canonicalID })
            ?? candidates.first(where: { $0.bundleIdentifier == target.bundleIdentifier && $0.pid == target.pid && $0.displayName == target.displayName })
            ?? candidates.first(where: { $0.bundleIdentifier == target.bundleIdentifier && $0.pid == target.pid })
            ?? candidates.first(where: { $0.bundleIdentifier == target.bundleIdentifier })
    }

    static func relatedProcessIDs(for item: MenuBarItemSnapshot) -> Set<Int32> {
        var pids = Set<Int32>()
        if item.pid > 0 {
            pids.insert(item.pid)
        }
        let bid = item.bundleIdentifier
        guard !bid.isEmpty else { return pids }
        let isTargetPIDAlive = item.pid > 0
            && (NSRunningApplication(processIdentifier: item.pid)?.isTerminated == false)
        for app in NSWorkspace.shared.runningApplications {
            guard let appBid = app.bundleIdentifier, !appBid.isEmpty else { continue }
            if isTargetPIDAlive
                && appBid.caseInsensitiveCompare(bid) == .orderedSame
                && app.processIdentifier != item.pid {
                continue
            }
            if BundleIdentityMatcher.areRelated(bid, appBid) {
                pids.insert(app.processIdentifier)
            }
        }
        return pids
    }

    static func visibleWindowIDs(for pids: Set<Int32>) -> Set<UInt32> {
        guard !pids.isEmpty else { return [] }
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = Set<UInt32>()
        for w in wins {
            guard let winPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pids.contains(winPID),
                  let winID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bDict = w[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: bDict as CFDictionary) else {
                continue
            }
            if bounds.width < 10 || bounds.height < 10 {
                continue
            }
            if bounds.height <= 46 && bounds.minY <= 12 {
                continue
            }
            ids.insert(winID)
        }
        return ids
    }

    static func visibleStatusPopoverWindowIDs(for pids: Set<Int32>) -> Set<UInt32> {
        guard !pids.isEmpty else { return [] }
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = Set<UInt32>()
        for w in wins {
            guard let winPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pids.contains(winPID),
                  let winID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bDict = w[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: bDict as CFDictionary),
                  bounds.width >= 40,
                  bounds.height > 46 else {
                continue
            }
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer >= 100
                || (layer >= 3 && bounds.minY <= 95 && bounds.width <= 920 && bounds.height <= 880)
                || (layer == 0 && bounds.minY >= 20 && bounds.minY <= 58 && bounds.width <= 580 && bounds.height <= 720) {
                ids.insert(winID)
            }
        }
        return ids
    }

    static func visibleRegularDesktopWindowIDs(for pids: Set<Int32>) -> Set<UInt32> {
        guard !pids.isEmpty else { return [] }
        let popoverIDs = visibleStatusPopoverWindowIDs(for: pids)
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = Set<UInt32>()
        for w in wins {
            guard let winPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pids.contains(winPID),
                  let winID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  !popoverIDs.contains(winID),
                  let bDict = w[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: bDict as CFDictionary) else {
                continue
            }
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer == 0 && bounds.width >= 200 && bounds.height >= 150 {
                ids.insert(winID)
            }
        }
        return ids
    }

    static func visiblePopupMenuWindowIDs() -> Set<UInt32> {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ignoredBundleIDs: Set<String> = [
            "com.apple.screencaptureui",
            "com.apple.notificationcenterui",
            "com.apple.UserNotificationCenter",
            "com.apple.Spotlight",
            "com.apple.windowserver",
            "com.apple.dock",
            "com.apple.finder",
            "com.apple.WindowManager"
        ]
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = Set<UInt32>()
        for w in wins {
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let ownerPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let ownerName = (w[kCGWindowOwnerName as String] as? String) ?? ""
            if ownerName == "Window Server" || ownerName == "Dock" {
                continue
            }
            guard let winID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            if ownerPID > 0, let bid = RunningAppCache.bundleID(forPID: ownerPID) {
                if ignoredBundleIDs.contains(bid) {
                    continue
                }
                if bid == "com.apple.controlcenter",
                   let wName = w[kCGWindowName as String] as? String,
                   wName.localizedCaseInsensitiveContains("banner") {
                    continue
                }
            }
            if layer >= 100 {
                ids.insert(winID)
                continue
            }
            if layer >= 8,
               ownerPID != ownPID,
               let bDict = w[kCGWindowBounds as String] as? [String: Any],
               let bounds = CGRect(dictionaryRepresentation: bDict as CFDictionary),
               bounds.height > 44,
               bounds.minY <= 80,
               bounds.width <= 900 {
                ids.insert(winID)
            }
        }
        return ids
    }

    private func didItemRespondVisually(
        relatedPIDs: Set<Int32>,
        wasAlreadyFrontmost: Bool,
        beforeWindowIDs: Set<UInt32>,
        beforePopupWindowIDs: Set<UInt32>,
        axElement: AXUIElement?
    ) -> Bool {
        if !wasAlreadyFrontmost,
           let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           relatedPIDs.contains(frontPID) {
            return true
        }
        let afterIDs = Self.visibleWindowIDs(for: relatedPIDs)
        if !afterIDs.subtracting(beforeWindowIDs).isEmpty {
            return true
        }
        let afterPopups = Self.visiblePopupMenuWindowIDs()
        if !afterPopups.subtracting(beforePopupWindowIDs).isEmpty {
            return true
        }
        if let axElement {
            var selectedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axElement, kAXSelectedAttribute as CFString, &selectedRef) == .success,
               let selected = selectedRef as? Bool, selected {
                return true
            }
            var chRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axElement, kAXChildrenAttribute as CFString, &chRef) == .success,
               let children = chRef as? [AXUIElement], !children.isEmpty {
                return true
            }
        }
        return false
    }

    func moveItem(
        _ item: MenuBarItemSnapshot,
        to targetSection: MenuBarSection,
        catalog: MenuBarCatalogService,
        separatorEngine: StatusBarSeparatorEngine,
        activeProfile: BarProfile,
        systemMenuBarPrefs: SystemMenuBarPreferencesService? = nil
    ) async -> ReorderOutcome {
        guard AXIsProcessTrusted() else {
            return .needsAccessibilityPermission
        }
        guard item.isMovable else {
            return .itemPinnedBySystem
        }

        separatorEngine.applyMode(.allExpandedForOrganizing)
        // Wait cleanly for macOS 27 MenuBarAgent to restore hidden items & divider frames.
        try? await Task.sleep(for: .milliseconds(320))

        var boundaries = separatorEngine.currentBoundaries()
        var liveItem = await findLiveItem(matching: item, catalog: catalog, boundaries: boundaries, ownIDs: separatorEngine.ownStatusWindowNumbers(), profile: activeProfile)
        if liveItem == nil || !(liveItem.map { ScreenMenuBarBounds.isOnscreen($0.bounds) } ?? false) {
            try? await Task.sleep(for: .milliseconds(200))
            boundaries = separatorEngine.currentBoundaries()
            liveItem = await findLiveItem(matching: item, catalog: catalog, boundaries: boundaries, ownIDs: separatorEngine.ownStatusWindowNumbers(), profile: activeProfile)
        }

        // Already geometrically inside the target zone relative to dividers?
        if let live = liveItem, ScreenMenuBarBounds.isOnscreen(live.bounds), isItem(live, insideSection: targetSection, boundaries: boundaries) {
            return .success
        }

        // Bartender 7 primary mouse-free reorder on macOS 27 via com.apple.MenuBar.plist (`TrailingItemPreferredPositions`),
        // when the user has granted bookmark access; verifies layout via live AX rescan and falls back cleanly to Cmd+drag if needed.
        if let prefs = systemMenuBarPrefs,
           prefs.hasMenuBarPlistBookmark,
           !item.isSystemItem,
           prefs.moveStatusItemInMenuBarPlist(bundleID: item.bundleIdentifier, targetSection: targetSection) {
            try? await Task.sleep(for: .milliseconds(220))
            let afterBoundaries = separatorEngine.currentBoundaries()
            if let confirmed = await findLiveItem(
                matching: item,
                catalog: catalog,
                boundaries: afterBoundaries,
                ownIDs: separatorEngine.ownStatusWindowNumbers(),
                profile: activeProfile
            ), ScreenMenuBarBounds.isOnscreen(confirmed.bounds), isItem(confirmed, insideSection: targetSection, boundaries: afterBoundaries) {
                return .success
            }
            liveItem = await findLiveItem(matching: item, catalog: catalog, boundaries: afterBoundaries, ownIDs: separatorEngine.ownStatusWindowNumbers(), profile: activeProfile)
        }

        guard let live = liveItem, ScreenMenuBarBounds.isOnscreen(live.bounds) else {
            return .boundsUnavailable
        }

        for attempt in 0..<2 {
            let currentBoundaries = separatorEngine.currentBoundaries()
            guard let currentLive = await findLiveItem(
                matching: item,
                catalog: catalog,
                boundaries: currentBoundaries,
                ownIDs: separatorEngine.ownStatusWindowNumbers(),
                profile: activeProfile
            ), ScreenMenuBarBounds.isOnscreen(currentLive.bounds) else {
                break
            }

            if isItem(currentLive, insideSection: targetSection, boundaries: currentBoundaries) {
                return .success
            }

            let overshoot = attempt == 0 ? 10.0 : 24.0
            guard let targetX = computeTargetX(
                for: targetSection,
                fromMidX: currentLive.bounds.midX,
                boundaries: currentBoundaries,
                itemWidth: currentLive.bounds.width,
                overshoot: overshoot
            ) else {
                return .boundsUnavailable
            }

            let dragY = currentLive.bounds.midY
            let sourcePoint = CGPoint(x: currentLive.bounds.midX, y: dragY)
            let destinationPoint = CGPoint(x: targetX, y: dragY)

            if abs(destinationPoint.x - sourcePoint.x) < 4 {
                return .success
            }

            await performCommandDrag(from: sourcePoint, to: destinationPoint, windowID: currentLive.windowID)
            try? await Task.sleep(for: .milliseconds(220))
        }

        let finalBoundaries = separatorEngine.currentBoundaries()
        if let finalLive = await findLiveItem(
            matching: item,
            catalog: catalog,
            boundaries: finalBoundaries,
            ownIDs: separatorEngine.ownStatusWindowNumbers(),
            profile: activeProfile
        ), isItem(finalLive, insideSection: targetSection, boundaries: finalBoundaries) {
            return .success
        }

        return .dragDidNotMove
    }

    private func findLiveItem(
        matching item: MenuBarItemSnapshot,
        catalog: MenuBarCatalogService,
        boundaries: DividerBoundaries,
        ownIDs: Set<UInt32>,
        profile: BarProfile
    ) async -> MenuBarItemSnapshot? {
        let refreshed = catalog.scanMenuBarItems(
            boundaries: boundaries,
            ownWindowNumbers: ownIDs,
            profile: profile
        )
        return bestLiveMatch(for: item, in: refreshed)
    }

    private func isItem(
        _ item: MenuBarItemSnapshot,
        insideSection section: MenuBarSection,
        boundaries: DividerBoundaries
    ) -> Bool {
        let midX = item.bounds.midX
        switch section {
        case .alwaysShown:
            if let hiddenMax = boundaries.hiddenDividerMaxX {
                return midX >= hiddenMax - 2
            }
            if let mainMin = boundaries.mainToggleMinX {
                return midX >= mainMin - 2
            }
            return false

        case .hidden:
            guard let hiddenMin = boundaries.hiddenDividerMinX else { return false }
            if midX > hiddenMin + 2 { return false }
            if let alwaysMax = boundaries.alwaysHiddenDividerMaxX, alwaysMax < hiddenMin {
                return midX >= alwaysMax - 2
            }
            return true

        case .alwaysHidden:
            if let alwaysMin = boundaries.alwaysHiddenDividerMinX {
                return midX <= alwaysMin + 2
            }
            if let hiddenMin = boundaries.hiddenDividerMinX {
                return midX < hiddenMin - 20
            }
            return false
        }
    }

    /// Moves an item physically past a neighbor inside the same section.
    func shiftItemWithinSection(
        _ item: MenuBarItemSnapshot,
        towardLeft: Bool,
        allItems: [MenuBarItemSnapshot],
        catalog: MenuBarCatalogService,
        separatorEngine: StatusBarSeparatorEngine,
        activeProfile: BarProfile
    ) async -> ReorderOutcome {
        guard AXIsProcessTrusted() else { return .needsAccessibilityPermission }
        guard item.isMovable else { return .itemPinnedBySystem }

        separatorEngine.applyMode(.allExpandedForOrganizing)
        try? await Task.sleep(for: .milliseconds(280))

        let boundaries = separatorEngine.currentBoundaries()
        let ownIDs = separatorEngine.ownStatusWindowNumbers()
        let refreshed = catalog.scanMenuBarItems(
            boundaries: boundaries,
            ownWindowNumbers: ownIDs,
            profile: activeProfile
        )

        let sameSection = refreshed
            .filter { $0.section == item.section && !$0.isOffscreen && ScreenMenuBarBounds.isOnscreen($0.bounds) }
            .sorted { $0.bounds.x < $1.bounds.x }

        guard let idx = sameSection.firstIndex(where: { $0.key.canonicalID == item.key.canonicalID && $0.pid == item.pid }) else {
            return .boundsUnavailable
        }

        let liveItem = sameSection[idx]
        let neighborIdx = towardLeft ? idx - 1 : idx + 1
        guard neighborIdx >= 0, neighborIdx < sameSection.count else {
            return .success
        }
        let neighbor = sameSection[neighborIdx]
        guard neighbor.isMovable else { return .itemPinnedBySystem }

        let targetX = towardLeft
            ? max(140.0, neighbor.bounds.x - 10.0)
            : neighbor.bounds.x + neighbor.bounds.width + 10.0
        let dragY = liveItem.bounds.midY

        await performCommandDrag(
            from: CGPoint(x: liveItem.bounds.midX, y: dragY),
            to: CGPoint(x: targetX, y: dragY),
            windowID: liveItem.windowID
        )
        try? await Task.sleep(for: .milliseconds(180))
        return .success
    }

    private func computeTargetX(
        for section: MenuBarSection,
        fromMidX: Double,
        boundaries: DividerBoundaries,
        itemWidth: Double,
        overshoot: Double
    ) -> Double? {
        let halfW = max(10.0, itemWidth * 0.5)
        let notchFloor: Double = (NSScreen.main ?? NSScreen.screens.first)?.auxiliaryTopRightArea
            .map { Double($0.minX) + 12.0 } ?? 160.0

        switch section {
        case .alwaysShown:
            if let hiddenMax = boundaries.hiddenDividerMaxX {
                if fromMidX < hiddenMax {
                    let rightAnchor = max(hiddenMax, (boundaries.mainToggleMinX ?? hiddenMax) + 26.0)
                    return rightAnchor + halfW + overshoot
                }
                return hiddenMax + 6.0
            }
            if let mainMin = boundaries.mainToggleMinX {
                return mainMin + 26.0 + halfW + 6.0
            }
            return nil

        case .hidden:
            guard let hiddenMin = boundaries.hiddenDividerMinX else { return nil }
            if fromMidX >= hiddenMin {
                if let alwaysMax = boundaries.alwaysHiddenDividerMaxX, alwaysMax < hiddenMin {
                    return max(notchFloor, max(alwaysMax + halfW + 4.0, hiddenMin - halfW - overshoot))
                }
                return max(notchFloor, hiddenMin - halfW - overshoot)
            } else if let alwaysMax = boundaries.alwaysHiddenDividerMaxX, fromMidX < alwaysMax {
                return min(hiddenMin - 8.0, alwaysMax + halfW + overshoot)
            }
            return max(notchFloor, hiddenMin - 8.0)

        case .alwaysHidden:
            if let alwaysMin = boundaries.alwaysHiddenDividerMinX {
                return max(notchFloor, alwaysMin - halfW - overshoot)
            }
            if let hiddenMin = boundaries.hiddenDividerMinX {
                return max(notchFloor, hiddenMin - halfW - 36.0 - overshoot)
            }
            return nil
        }
    }

    /// Bartender 7 cursor-free click via `CGEventPostToPid` (decompiled `FUN_10085aad8`):
    /// binds double fields 91/92/51 to `windowID` and integer click markers at window-local (1, 1), never moving the user's cursor.
    private func performPIDClick(
        pid: Int32,
        windowID: UInt32,
        clickKind: MenuBarClickKind = .left,
        modifiers: CGEventFlags = []
    ) async {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let dummyPoint = CGPoint(x: 1.0, y: 1.0)
        let downType: CGEventType = (clickKind == .right) ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = (clickKind == .right) ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = (clickKind == .right) ? .right : .left
        let buttonNumber: Int64 = (clickKind == .right) ? 1 : 0

        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: dummyPoint, mouseButton: button),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: dummyPoint, mouseButton: button) else {
            return
        }

        let optionDown = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: true) : nil
        let optionUp = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: false) : nil

        down.flags = modifiers
        up.flags = modifiers
        Self.bindWindow(down, windowID)
        Self.bindWindow(up, windowID)

        if let f0 = CGEventField(rawValue: 0) {
            down.setIntegerValueField(f0, value: 0xbc0220)
            up.setIntegerValueField(f0, value: 0xbc0221)
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        up.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        if let f42 = CGEventField(rawValue: 0x2a) {
            down.setIntegerValueField(f42, value: 1)
            up.setIntegerValueField(f42, value: 1)
        }

        optionDown?.post(tap: .cgSessionEventTap)
        down.postToPid(pid)
        try? await Task.sleep(for: .milliseconds(24))
        up.postToPid(pid)
        if let optionUp {
            try? await Task.sleep(for: .milliseconds(80))
            optionUp.post(tap: .cgSessionEventTap)
        }
    }

    static func liveWindowBounds(for windowID: UInt32) -> CGRect? {
        guard windowID > 0,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let first = list.first,
              (first[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
              let dict = first[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
              rect.width > 1.5, rect.height > 4 else {
            return nil
        }
        return rect
    }

    /// Ice-style session event click bound directly to `windowID` (`clickState = 1` on down, `0` on up,
    /// double mouseUp to avoid stuck highlight state) without fighting cursor hit-testing.
    private func performWindowBoundSessionClick(
        at point: CGPoint,
        windowID: UInt32,
        clickKind: MenuBarClickKind = .left,
        modifiers: CGEventFlags = []
    ) async {
        guard windowID > 0, let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.localEventsSuppressionInterval = 0

        let downType: CGEventType = (clickKind == .right) ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = (clickKind == .right) ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = (clickKind == .right) ? .right : .left
        let buttonNumber: Int64 = (clickKind == .right) ? 1 : 0

        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button) else {
            return
        }

        down.flags = modifiers
        up.flags = modifiers
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        up.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        Self.bindWindow(down, windowID)
        Self.bindWindow(up, windowID)

        down.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(28))
        up.post(tap: .cgSessionEventTap)
    }

    /// Physical HID click on `.cghidEventTap`: warps hardware cursor first so MenuBarAgent & Qt apps (`Macs Fan Control`)
    /// register real pointer presence, posts clean mouse down/up (`clickState = 1` down / `0` up), then restores cursor.
    private func performHIDClick(
        at point: CGPoint,
        clickKind: MenuBarClickKind = .left,
        modifiers: CGEventFlags = [],
        holdAfterUpMs: UInt64 = 55
    ) async {
        let savedCursor = CGEvent(source: nil)?.location
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.localEventsSuppressionInterval = 0

        let downType: CGEventType = (clickKind == .right) ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = (clickKind == .right) ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = (clickKind == .right) ? .right : .left
        let buttonNumber: Int64 = (clickKind == .right) ? 1 : 0

        let optionDown = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: true) : nil
        let optionUp = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: false) : nil

        optionDown?.post(tap: .cghidEventTap)

        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: button)
        move?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(32))

        if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button) {
            down.flags = modifiers
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            down.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
            down.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(36))

        if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button) {
            up.flags = modifiers
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            up.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
            up.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(holdAfterUpMs))

        if let savedCursor {
            CGWarpMouseCursorPosition(savedCursor)
            try? await Task.sleep(for: .milliseconds(10))
            CGWarpMouseCursorPosition(savedCursor)
        }

        if let optionUp {
            try? await Task.sleep(for: .milliseconds(60))
            optionUp.post(tap: .cghidEventTap)
        }
    }

    /// Bartender-style: bind the synthetic event to the icon's window (fields 91/92 + 51, integer and double) so delivery does not depend on cursor hit-testing.
    nonisolated fileprivate static func bindWindow(_ event: CGEvent?, _ windowID: UInt32) {
        guard let event, windowID > 0 else { return }
        if let f91 = CGEventField(rawValue: 91) {
            event.setIntegerValueField(f91, value: Int64(windowID))
            event.setDoubleValueField(f91, value: Double(windowID))
        }
        if let f92 = CGEventField(rawValue: 92) {
            event.setIntegerValueField(f92, value: Int64(windowID))
            event.setDoubleValueField(f92, value: Double(windowID))
        }
        if let f51 = CGEventField(rawValue: 51) {
            event.setDoubleValueField(f51, value: Double(windowID))
        }
    }

    private func performCommandDrag(from start: CGPoint, to end: CGPoint, windowID: UInt32 = 0) async {
        let savedCursor = CGEvent(source: nil)?.location
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.localEventsSuppressionInterval = 0

        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: start, mouseButton: .left)
        Self.bindWindow(move, windowID)
        move?.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(30))

        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left)
        down?.flags = .maskCommand
        Self.bindWindow(down, windowID)
        down?.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(60))

        let steps = 14
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let intermediate = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            let drag = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: intermediate, mouseButton: .left)
            drag?.flags = .maskCommand
            Self.bindWindow(drag, windowID)
            drag?.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(14))
        }

        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: end, mouseButton: .left)
        up?.flags = .maskCommand
        Self.bindWindow(up, windowID)
        up?.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(30))

        if let savedCursor {
            CGWarpMouseCursorPosition(savedCursor)
        }
    }
}
