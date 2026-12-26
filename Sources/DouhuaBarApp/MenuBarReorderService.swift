import AppKit
import ApplicationServices
import CoreGraphics
import DouhuaBarCore
import Darwin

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
            let itemScreen = (!item.isOffscreen && ScreenMenuBarBounds.isOnscreen(item.bounds))
                ? ScreenMenuBarBounds.quartzScreen(for: item.bounds.cgRect)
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
                let targetPIDs = Self.relatedProcessIDs(for: item)
                for _ in 0..<18 {
                    if Task.isCancelled { return false }
                    try? await Task.sleep(for: .milliseconds(45))
                    if Task.isCancelled { return false }
                    let boundaries = separatorEngine.currentBoundaries()
                    let ownIDs = separatorEngine.ownStatusWindowNumbers()
                    let refreshed = await catalog.scanMenuBarItems(
                        boundaries: boundaries,
                        ownWindowNumbers: ownIDs,
                        profile: dummyProfile,
                        ignoreDividerGeometryForSavedRules: true,
                        defaultSectionForUnsaved: defaultNewItemSection,
                        onlyPIDs: targetPIDs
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
                let targetPIDs = Self.relatedProcessIDs(for: item)
                var lastMatchedMidX: Double?
                var stableCount = 0
                for step in 0..<11 {
                    if Task.isCancelled { return false }
                    try? await Task.sleep(for: .milliseconds(45))
                    if Task.isCancelled { return false }

                    if step == 5 && revealMode != .allExpandedForOrganizing {
                        revealMode = .allExpandedForOrganizing
                        separatorEngine.applyMode(revealMode)
                        try? await Task.sleep(for: .milliseconds(60))
                        if Task.isCancelled { return false }
                    }

                    let boundaries = separatorEngine.currentBoundaries()
                    let ownIDs = separatorEngine.ownStatusWindowNumbers()
                    let refreshed = await catalog.scanMenuBarItems(
                        boundaries: boundaries,
                        ownWindowNumbers: ownIDs,
                        profile: dummyProfile,
                        ignoreDividerGeometryForSavedRules: false,
                        defaultSectionForUnsaved: defaultNewItemSection,
                        onlyPIDs: targetPIDs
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
            }
        }

        guard !Task.isCancelled else { return false }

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
        if modifierFlags.contains(.control) {
            cgFlags.insert(.maskControl)
        }

        // Refresh live window bounds directly from WindowServer (Ice pattern) so we never click stale coordinates.
        let liveBounds: CGRect? = targetItem.windowID > 0 ? Self.liveWindowBounds(for: targetItem.windowID) : nil
        let effectiveRect: CodableRect = liveBounds.map { CodableRect($0) } ?? targetItem.bounds
        let hasLiveOnscreenBounds = (!targetItem.isOffscreen || liveBounds != nil) && ScreenMenuBarBounds.isOnscreen(effectiveRect)
        let center = CGPoint(x: effectiveRect.midX, y: effectiveRect.midY)
        let holdMs = AppCompatibilityRegistry.cursorHoldAfterClickUpMs(bundleID: targetItem.bundleIdentifier)
        let allowPIDFallback = !AppCompatibilityRegistry.skipPIDClickFallback(bundleID: targetItem.bundleIdentifier)

        // Strict single-trigger click pipeline:
        // 1) When onscreen coordinates are live, deliver exactly ONE tagged physical HID click and return.
        // 2) When offscreen (no live onscreen bounds), try AX once (when unmodified), else PID-click once,
        //    else (left-click non-system only) activate the owning app — never chaining multiple clicks.
        if hasLiveOnscreenBounds {
            guard !Task.isCancelled else { return false }
            await performHIDClick(at: center, clickKind: clickKind, modifiers: cgFlags, holdAfterUpMs: holdMs)
            return true
        }

        if clickKind == .right {
            if let axElement, cgFlags.isEmpty {
                guard !Task.isCancelled else { return false }
                AXUIElementSetMessagingTimeout(axElement, 0.25)
                let err = AXUIElementPerformAction(axElement, "AXShowMenu" as CFString)
                if err == .success || err == .cannotComplete {
                    return true
                }
            }

            if allowPIDFallback, targetItem.windowID > 0, targetItem.pid > 0 {
                guard !Task.isCancelled else { return false }
                let localPoint = CGPoint(
                    x: max(1.0, effectiveRect.width * 0.5),
                    y: max(1.0, effectiveRect.height * 0.5)
                )
                let postPID = Self.liveWindowOwnerPID(for: targetItem.windowID) ?? targetItem.pid
                await performPIDClick(
                    pid: postPID,
                    windowID: targetItem.windowID,
                    windowLocalPoint: localPoint,
                    clickKind: .right,
                    modifiers: cgFlags
                )
                return true
            }

            return false
        }

        if let axElement, cgFlags.isEmpty {
            guard !Task.isCancelled else { return false }
            AXUIElementSetMessagingTimeout(axElement, 0.25)
            var actionsRef: CFArray?
            let actionNames = (AXUIElementCopyActionNames(axElement, &actionsRef) == .success)
                ? (actionsRef as? [String] ?? [])
                : []
            let preferredAction = actionNames.contains("AXShowMenu") ? "AXShowMenu" : kAXPressAction
            let err = AXUIElementPerformAction(axElement, preferredAction as CFString)
            if err == .success || err == .cannotComplete {
                return true
            }
        }

        if allowPIDFallback, targetItem.windowID > 0, targetItem.pid > 0 {
            guard !Task.isCancelled else { return false }
            let localPoint = CGPoint(
                x: max(1.0, effectiveRect.width * 0.5),
                y: max(1.0, effectiveRect.height * 0.5)
            )
            let postPID = Self.liveWindowOwnerPID(for: targetItem.windowID) ?? targetItem.pid
            await performPIDClick(
                pid: postPID,
                windowID: targetItem.windowID,
                windowLocalPoint: localPoint,
                clickKind: .left,
                modifiers: cgFlags
            )
            return true
        }

        if !targetItem.isSystemItem {
            guard !Task.isCancelled else { return false }
            if let parentPrefix = BundleIdentityMatcher.parentBundleIdentifier(for: targetItem.bundleIdentifier),
               let parentApp = NSWorkspace.shared.runningApplications.first(where: {
                   !$0.isTerminated && $0.bundleIdentifier?.caseInsensitiveCompare(parentPrefix) == .orderedSame
               }) {
                parentApp.unhide()
                if parentApp.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
            if targetItem.pid > 0,
               let runningApp = NSRunningApplication(processIdentifier: targetItem.pid),
               !runningApp.isTerminated {
                runningApp.unhide()
                if runningApp.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
            if !targetItem.bundleIdentifier.isEmpty,
               let fallbackApp = NSWorkspace.shared.runningApplications.first(where: {
                   !$0.isTerminated && $0.bundleIdentifier?.caseInsensitiveCompare(targetItem.bundleIdentifier) == .orderedSame
               }),
               fallbackApp.processIdentifier != targetItem.pid {
                fallbackApp.unhide()
                if fallbackApp.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
        }

        return false
    }

    private func bestLiveMatch(for target: MenuBarItemSnapshot, in candidates: [MenuBarItemSnapshot]) -> MenuBarItemSnapshot? {
        let isTargetPIDAlive = RunningAppCache.isProcessAlive(target.pid)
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
        let isTargetPIDAlive = RunningAppCache.isProcessAlive(item.pid)
        for app in RunningAppCache.shared.entriesByPID.values {
            guard let appBid = app.bundleIdentifier, !appBid.isEmpty else { continue }
            if isTargetPIDAlive
                && appBid.caseInsensitiveCompare(bid) == .orderedSame
                && app.pid != item.pid {
                continue
            }
            if BundleIdentityMatcher.areRelated(bid, appBid) {
                pids.insert(app.pid)
            }
        }
        return pids
    }

    struct CombinedActivationWindowSnapshot: Sendable {
        let regularWindowIDs: Set<UInt32>
        let popoverWindowIDs: Set<UInt32>
        let desktopWindowIDs: Set<UInt32>
        let popupMenuWindowIDs: Set<UInt32>
    }

    private nonisolated static let windowPollQueue = DispatchQueue(label: "com.douhuabar.windowpoll", qos: .userInitiated)

    nonisolated static func observeActivationWindowStateAsync(for pids: Set<Int32>) async -> CombinedActivationWindowSnapshot {
        await withCheckedContinuation { continuation in
            windowPollQueue.async {
                continuation.resume(returning: observeActivationWindowState(for: pids))
            }
        }
    }

    nonisolated static func observeActivationWindowState(for pids: Set<Int32>) -> CombinedActivationWindowSnapshot {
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
        let wins = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let displayFrames = ScreenMenuBarBounds.activeDisplayQuartzFrames()

        var regularIDs = Set<UInt32>()
        var popoverIDs = Set<UInt32>()
        var candidateDesktopIDs = Set<UInt32>()
        var popupMenuIDs = Set<UInt32>()

        for w in wins {
            guard let winID = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let ownerPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let ownerName = (w[kCGWindowOwnerName as String] as? String) ?? ""
            let bounds = (w[kCGWindowBounds as String] as? [String: Any])
                .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }

            let localMinY: CGFloat? = bounds.map { b in
                let matched = displayFrames.first { d in
                    d.minX - 24.0 <= b.midX
                        && b.midX <= d.maxX + 24.0
                        && d.minY - 20.0 <= b.minY
                        && b.minY <= d.maxY
                }
                return matched.map { b.minY - $0.minY } ?? b.minY
            }

            if pids.contains(ownerPID), let bounds, let localMinY {
                if bounds.width >= 10 && bounds.height >= 10 && !(bounds.height <= 46 && localMinY <= 12) {
                    regularIDs.insert(winID)
                }
                if bounds.width >= 40 && bounds.height > 46 {
                    if layer >= 100
                        || (layer >= 3 && localMinY <= 95 && bounds.width <= 920 && bounds.height <= 880)
                        || (layer == 0 && localMinY >= 20 && localMinY <= 58 && bounds.width <= 580 && bounds.height <= 720) {
                        popoverIDs.insert(winID)
                    }
                }
                if layer == 0 && bounds.width >= 200 && bounds.height >= 150 {
                    candidateDesktopIDs.insert(winID)
                }
            }

            if ownerName == "Window Server" || ownerName == "Dock" {
                continue
            }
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
                popupMenuIDs.insert(winID)
                continue
            }
            if layer >= 8,
               ownerPID != ownPID,
               let bounds,
               let localMinY,
               bounds.height > 44,
               localMinY <= 80,
               bounds.width <= 900 {
                popupMenuIDs.insert(winID)
            }
        }
        let desktopIDs = candidateDesktopIDs.subtracting(popoverIDs)
        return CombinedActivationWindowSnapshot(
            regularWindowIDs: regularIDs,
            popoverWindowIDs: popoverIDs,
            desktopWindowIDs: desktopIDs,
            popupMenuWindowIDs: popupMenuIDs
        )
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
           prefs.moveStatusItemInMenuBarPlist(
               bundleID: item.bundleIdentifier,
               itemTitle: item.key.itemTitle,
               axIdentifier: item.key.axIdentifier,
               targetSection: targetSection
           ) {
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
            let itemScreen = ScreenMenuBarBounds.quartzScreen(for: currentLive.bounds.cgRect)
            guard let targetX = computeTargetX(
                for: targetSection,
                fromMidX: currentLive.bounds.midX,
                boundaries: currentBoundaries,
                itemWidth: currentLive.bounds.width,
                overshoot: overshoot,
                itemScreen: itemScreen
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
        let refreshed = await catalog.scanMenuBarItems(
            boundaries: boundaries,
            ownWindowNumbers: ownIDs,
            profile: profile,
            onlyPIDs: Self.relatedProcessIDs(for: item)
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
        let refreshed = await catalog.scanMenuBarItems(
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

        let initialItemMidX = liveItem.bounds.midX
        let itemScreen = ScreenMenuBarBounds.quartzScreen(for: liveItem.bounds.cgRect) ?? NSScreen.main ?? NSScreen.screens.first
        let leftFloor = itemScreen?.auxiliaryTopRightArea.map { Double($0.minX) + 12.0 }
            ?? (Double(itemScreen?.frame.minX ?? 0.0) + 140.0)
        let targetX = towardLeft
            ? max(leftFloor, neighbor.bounds.x - 10.0)
            : neighbor.bounds.x + neighbor.bounds.width + 10.0
        let dragY = liveItem.bounds.midY

        await performCommandDrag(
            from: CGPoint(x: initialItemMidX, y: dragY),
            to: CGPoint(x: targetX, y: dragY),
            windowID: liveItem.windowID
        )
        try? await Task.sleep(for: .milliseconds(220))

        let postRescan = await catalog.scanMenuBarItems(
            boundaries: separatorEngine.currentBoundaries(),
            ownWindowNumbers: separatorEngine.ownStatusWindowNumbers(),
            profile: activeProfile
        )
        guard let afterItem = postRescan.first(where: {
            $0.key.canonicalID == item.key.canonicalID
                && $0.pid == item.pid
                && !$0.isOffscreen
                && ScreenMenuBarBounds.isOnscreen($0.bounds)
        }) else {
            return .dragDidNotMove
        }
        if let afterNeighbor = postRescan.first(where: {
            $0.key.canonicalID == neighbor.key.canonicalID
                && $0.pid == neighbor.pid
                && !$0.isOffscreen
                && ScreenMenuBarBounds.isOnscreen($0.bounds)
        }) {
            let didSwap = towardLeft
                ? (afterItem.bounds.midX < afterNeighbor.bounds.midX)
                : (afterItem.bounds.midX > afterNeighbor.bounds.midX)
            return didSwap ? .success : .dragDidNotMove
        }
        let didShift = towardLeft
            ? (afterItem.bounds.midX < initialItemMidX - 6.0)
            : (afterItem.bounds.midX > initialItemMidX + 6.0)
        return didShift ? .success : .dragDidNotMove
    }

    private func computeTargetX(
        for section: MenuBarSection,
        fromMidX: Double,
        boundaries: DividerBoundaries,
        itemWidth: Double,
        overshoot: Double,
        itemScreen: NSScreen? = nil
    ) -> Double? {
        let halfW = max(10.0, itemWidth * 0.5)
        let resolvedScreen = itemScreen ?? NSScreen.main ?? NSScreen.screens.first
        let notchFloor: Double = resolvedScreen?.auxiliaryTopRightArea
            .map { Double($0.minX) + 12.0 }
            ?? (Double(resolvedScreen?.frame.minX ?? 0.0) + 160.0)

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

    /// Bartender 7 cursor-free click via `CGEventSetWindowLocation` + `SLEventPostToPid` (tagged `'DHUA'`).
    private func performPIDClick(
        pid: Int32,
        windowID: UInt32,
        windowLocalPoint: CGPoint = CGPoint(x: 1.0, y: 1.0),
        clickKind: MenuBarClickKind = .left,
        modifiers: CGEventFlags = []
    ) async {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let downType: CGEventType = (clickKind == .right) ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = (clickKind == .right) ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = (clickKind == .right) ? .right : .left
        let buttonNumber: Int64 = (clickKind == .right) ? 1 : 0

        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: windowLocalPoint, mouseButton: button),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: windowLocalPoint, mouseButton: button) else {
            return
        }

        let optionDown = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: true) : nil
        let optionUp = modifiers.contains(.maskAlternate) ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: false) : nil
        SyntheticEventTag.tag(optionDown)
        SyntheticEventTag.tag(optionUp)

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

        var didPostDown = false
        var didPostOptionDown = false
        defer {
            if didPostDown {
                _ = WindowServerBridge.postWindowLocalMouseEvent(up, windowLocalPoint: windowLocalPoint, targetPID: pid)
            }
            if didPostOptionDown, let optionUp {
                optionUp.post(tap: .cgSessionEventTap)
            }
        }

        guard !Task.isCancelled else { return }
        if let optionDown {
            optionDown.post(tap: .cgSessionEventTap)
            didPostOptionDown = true
        }
        _ = WindowServerBridge.postWindowLocalMouseEvent(down, windowLocalPoint: windowLocalPoint, targetPID: pid)
        didPostDown = true
        try? await Task.sleep(for: .milliseconds(24))
        _ = WindowServerBridge.postWindowLocalMouseEvent(up, windowLocalPoint: windowLocalPoint, targetPID: pid)
        didPostDown = false
        if didPostOptionDown, let optionUp {
            try? await Task.sleep(for: .milliseconds(80))
            optionUp.post(tap: .cgSessionEventTap)
            didPostOptionDown = false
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

    static func liveWindowOwnerPID(for windowID: UInt32) -> Int32? {
        guard windowID > 0,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let first = list.first,
              let pid = (first[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              pid > 0 else {
            return nil
        }
        return pid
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

        let physicalOptionHeld = CGEventSource.keyState(.combinedSessionState, key: 0x3a)
        let shouldSynthesizeOption = modifiers.contains(.maskAlternate) && !physicalOptionHeld
        let optionDown = shouldSynthesizeOption ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: true) : nil
        let optionUp = shouldSynthesizeOption ? CGEvent(keyboardEventSource: source, virtualKey: 0x3a, keyDown: false) : nil
        SyntheticEventTag.tag(optionDown)
        SyntheticEventTag.tag(optionUp)
        var didPostOptionDown = false
        var didRestoreCursor = false

        defer {
            if !didRestoreCursor, let savedCursor {
                CGWarpMouseCursorPosition(savedCursor)
            }
            if didPostOptionDown, let optionUp {
                optionUp.post(tap: .cghidEventTap)
            }
        }

        if let optionDown {
            optionDown.post(tap: .cghidEventTap)
            didPostOptionDown = true
        }

        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: button)
        SyntheticEventTag.tag(move)
        move?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(32))

        if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button) {
            down.flags = modifiers
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            down.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
            SyntheticEventTag.tag(down)
            down.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(36))

        if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button) {
            up.flags = modifiers
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            up.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
            SyntheticEventTag.tag(up)
            up.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(holdAfterUpMs))

        if let savedCursor {
            CGWarpMouseCursorPosition(savedCursor)
            try? await Task.sleep(for: .milliseconds(10))
            CGWarpMouseCursorPosition(savedCursor)
            didRestoreCursor = true
        }

        if didPostOptionDown {
            try? await Task.sleep(for: .milliseconds(60))
            optionUp?.post(tap: .cghidEventTap)
            didPostOptionDown = false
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
        var didPostMouseDown = false
        var lastPoint = start
        defer {
            if didPostMouseDown {
                let release = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: lastPoint, mouseButton: .left)
                release?.flags = .maskCommand
                SyntheticEventTag.tag(release)
                Self.bindWindow(release, windowID)
                release?.post(tap: .cgSessionEventTap)
            }
            if let savedCursor {
                CGWarpMouseCursorPosition(savedCursor)
            }
        }

        guard !Task.isCancelled else { return }
        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: start, mouseButton: .left)
        SyntheticEventTag.tag(move)
        Self.bindWindow(move, windowID)
        move?.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled else { return }

        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left)
        down?.flags = .maskCommand
        SyntheticEventTag.tag(down)
        Self.bindWindow(down, windowID)
        down?.post(tap: .cgSessionEventTap)
        didPostMouseDown = true
        try? await Task.sleep(for: .milliseconds(60))

        let steps = 14
        for step in 1...steps {
            if Task.isCancelled { break }
            let t = CGFloat(step) / CGFloat(steps)
            let intermediate = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            lastPoint = intermediate
            let drag = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: intermediate, mouseButton: .left)
            drag?.flags = .maskCommand
            SyntheticEventTag.tag(drag)
            Self.bindWindow(drag, windowID)
            drag?.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(14))
        }

        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: lastPoint, mouseButton: .left)
        up?.flags = .maskCommand
        SyntheticEventTag.tag(up)
        Self.bindWindow(up, windowID)
        up?.post(tap: .cgSessionEventTap)
        didPostMouseDown = false
        try? await Task.sleep(for: .milliseconds(30))

        if let savedCursor {
            CGWarpMouseCursorPosition(savedCursor)
        }
    }
}
