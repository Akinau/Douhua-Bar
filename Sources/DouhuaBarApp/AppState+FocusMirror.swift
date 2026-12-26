import AppKit
import CoreGraphics
import DouhuaBarCore
import Foundation

extension AppState {
    func captureAndRecordFocusStateFromAX() async {
        guard catalogService.hasAccessibilityPermission(prompt: false) else { return }
        if Date().timeIntervalSince(lastExplicitFocusDeactivatedAt) < 6.5 {
            lastObservedSystemFocusActive = false
            lastObservedFocusTitle = ""
            lastObservedFocusGlyph = nil
            lastObservedFocusFallbackSymbol = "moon.fill"
            syncFocusMirrorVisibility()
            return
        }
        if let state = catalogService.readSystemFocusAXState() {
            let nextTitle = !state.title.isEmpty ? state.title : state.description
            if nextTitle != lastObservedFocusTitle {
                lastObservedFocusGlyph = nil
            }
            lastObservedSystemFocusActive = true
            lastObservedFocusTitle = nextTitle
            lastObservedFocusFallbackSymbol = SystemFocusIconResolver.fallbackSymbolName(
                title: state.title,
                description: state.description
            )
            if (effectiveHidingEngine == .assessmentMode || nativeHidingService.isAssertionActive || isAnySnapshotUIOpen)
                && lastObservedFocusGlyph == nil
                && settings.enableScreenCaptureSnapshots
                && isScreenRecordingGranted {
                if let captured = await catalogService.captureSystemFocusGlyph(frame: state.frame) {
                    lastObservedFocusGlyph = captured
                }
            }
        } else {
            lastObservedSystemFocusActive = false
            lastObservedFocusTitle = ""
            lastObservedFocusGlyph = nil
            lastObservedFocusFallbackSymbol = "moon.fill"
        }
        syncFocusMirrorVisibility()
    }

    func probeFocusBeforeActivatingAssertionIfNeeded(plan: NativeHidingPlan) {
        guard !nativeHidingService.isAssertionActive,
              plan.shouldRestrict else { return }
        if let focusState = catalogService.readSystemFocusAXState() {
            let nextTitle = !focusState.title.isEmpty ? focusState.title : focusState.description
            if nextTitle != lastObservedFocusTitle {
                lastObservedFocusGlyph = nil
            }
            lastObservedSystemFocusActive = true
            lastObservedFocusTitle = nextTitle
            lastObservedFocusFallbackSymbol = SystemFocusIconResolver.fallbackSymbolName(
                title: focusState.title,
                description: focusState.description
            )
            if lastObservedFocusGlyph == nil,
               settings.enableScreenCaptureSnapshots,
               let cached = catalogService.cachedFocusSnapshot() {
                lastObservedFocusGlyph = cached
            }
        } else {
            lastObservedSystemFocusActive = false
            lastObservedFocusTitle = ""
            lastObservedFocusGlyph = nil
            lastObservedFocusFallbackSymbol = "moon.fill"
        }
    }

    func syncFocusMirrorVisibility() {
        // Rely strictly on live observed Focus state (AX + CGWindowList + DND notifications);
        // `com.apple.controlcenter` `FocusModes` (>0) stores the user preference (e.g. 18 = Show When Active),
        // NOT whether Focus is currently ON, so OR-ing it kept the mirror icon stuck after turning Focus OFF.
        let shouldShow = (effectiveHidingEngine == .assessmentMode || nativeHidingService.isAssertionActive)
            && NativeAssessmentHidingService.isAvailable
            && isNativeHidingCurrentlyActive
            && lastObservedSystemFocusActive
        let resolvedTooltip = lastObservedFocusTitle.isEmpty
            ? l10n.focusMirrorTooltip
            : "\(lastObservedFocusTitle) — \(l10n.focusMirrorTooltip)"
        separatorEngine.setFocusMirrorVisible(
            shouldShow,
            icon: lastObservedFocusGlyph,
            fallbackSymbolName: lastObservedFocusFallbackSymbol,
            tooltip: resolvedTooltip
        )
    }

    func handleFocusMirrorClicked() {
        focusMirrorSuspendTask?.cancel()
        let lease = nativeHidingService.beginGlobalSuspension(reason: "focusMirrorReveal")
        syncFocusMirrorVisibility()
        focusMirrorSuspendTask = Task { @MainActor [weak self] in
            defer {
                self?.nativeHidingService.endGlobalSuspension(lease, triggerImmediateReconcile: false)
                self?.syncNativeHidingIfNeeded()
                self?.syncFocusMirrorVisibility()
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            await self.refreshCatalog(captureSnapshots: false)
            if let realFocus = self.items.first(where: { self.catalogService.isSystemFocusItem($0) }) {
                _ = await self.reorderService.activateItem(
                    realFocus,
                    clickKind: .left,
                    modifierFlags: [],
                    defaultNewItemSection: self.settings.newItemsDefaultSection,
                    catalog: self.catalogService,
                    separatorEngine: self.separatorEngine,
                    currentMode: self.displayMode
                ) { _ in }
            }
            var sawPopover = false
            for step in 0..<75 {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                let popoverVisible = Self.isFocusPopoverWindowVisible()
                if popoverVisible {
                    sawPopover = true
                } else if sawPopover && step >= 4 {
                    break
                } else if !sawPopover && step >= 19 {
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self.captureAndRecordFocusStateFromAX()
            if self.lastObservedSystemFocusActive {
                self.scheduleDelayedFocusOffVerificationIfNeeded()
            } else {
                self.delayedFocusOffVerificationTask?.cancel()
            }
        }
    }

    func scheduleDelayedFocusOffVerificationIfNeeded() {
        delayedFocusOffVerificationTask?.cancel()
        guard lastObservedSystemFocusActive,
              settings.useNativeMacOS27Hiding,
              NativeAssessmentHidingService.isAvailable else {
            return
        }
        delayedFocusOffVerificationTask = Task { @MainActor [weak self] in
            // macOS keeps the dimmed Focus status item in the menu bar for ~3–6 seconds after turning Focus OFF.
            // Re-check at 3.5s first, and if still observed, confirm once more at 8.0s total.
            for delaySeconds in [3.5, 4.5] {
                try? await Task.sleep(for: .seconds(delaySeconds))
                guard !Task.isCancelled,
                      let self,
                      self.lastObservedSystemFocusActive,
                      self.nativeHidingService.isAssertionActive,
                      !self.hasActiveMenuBarTransition,
                      self.displayMode != .allExpandedForOrganizing else {
                    return
                }
                await self.probeSystemFocusStateAfterControlCenterInteraction(scheduleFollowUpIfActive: false)
                if !self.lastObservedSystemFocusActive {
                    return
                }
            }
        }
    }

    func probeSystemFocusStateAfterControlCenterInteraction(scheduleFollowUpIfActive: Bool = true) async {
        guard settings.useNativeMacOS27Hiding,
              NativeAssessmentHidingService.isAvailable,
              nativeHidingService.isAssertionActive,
              !hasActiveMenuBarTransition,
              displayMode != .allExpandedForOrganizing,
              catalogService.hasAccessibilityPermission(prompt: false) else {
            return
        }
        delayedFocusOffVerificationTask?.cancel()
        isProbingSystemFocus = true
        let coverToken = await nativeHidingService.beginVisibilityCover(maxDurationSeconds: 1.8)
        let lease = nativeHidingService.beginGlobalSuspension(reason: "focusStateProbe")
        var finishedCleanly = false
        defer {
            isProbingSystemFocus = false
            if !finishedCleanly {
                nativeHidingService.endGlobalSuspension(lease, triggerImmediateReconcile: false)
                syncNativeHidingIfNeeded()
                nativeHidingService.endVisibilityCover(coverToken)
                syncFocusMirrorVisibility()
            }
        }
        try? await Task.sleep(for: .milliseconds(120))

        var resolvedState: MenuBarCatalogService.SystemFocusAXState?
        for attempt in 0..<10 {
            guard !Task.isCancelled else { break }
            if let state = catalogService.readSystemFocusAXState(),
               state.frame.width > 4,
               ScreenMenuBarBounds.isOnscreen(state.frame) {
                resolvedState = state
                break
            }
            if attempt < 9 {
                try? await Task.sleep(for: .milliseconds(60))
            }
        }

        if !Task.isCancelled {
            if let state = resolvedState {
                try? await Task.sleep(for: .milliseconds(80))
                if !Task.isCancelled {
                    let nextTitle = !state.title.isEmpty ? state.title : state.description
                    if nextTitle != lastObservedFocusTitle {
                        lastObservedFocusGlyph = nil
                    }
                    lastObservedSystemFocusActive = true
                    lastObservedFocusTitle = nextTitle
                    lastObservedFocusFallbackSymbol = SystemFocusIconResolver.fallbackSymbolName(
                        title: state.title,
                        description: state.description
                    )
                    if settings.enableScreenCaptureSnapshots && isScreenRecordingGranted {
                        if let captured = await catalogService.captureSystemFocusGlyph(frame: state.frame) {
                            lastObservedFocusGlyph = captured
                        }
                    }
                }
            } else {
                lastObservedSystemFocusActive = false
                lastObservedFocusTitle = ""
                lastObservedFocusGlyph = nil
                lastObservedFocusFallbackSymbol = "moon.fill"
            }
            syncFocusMirrorVisibility()
        }

        nativeHidingService.endGlobalSuspension(lease, triggerImmediateReconcile: false)
        syncNativeHidingIfNeeded()
        try? await Task.sleep(for: .milliseconds(90))
        nativeHidingService.endVisibilityCover(coverToken)
        syncFocusMirrorVisibility()
        finishedCleanly = true

        if scheduleFollowUpIfActive && lastObservedSystemFocusActive {
            scheduleDelayedFocusOffVerificationIfNeeded()
        }
    }

    nonisolated static func isFocusPopoverWindowVisible() -> Bool {
        let ccPIDs = RunningAppCache.pids(forBundleIDs: [
            "com.apple.controlcenter",
            "com.apple.MenuBarAgent",
            "com.apple.Focus"
        ])
        guard !ccPIDs.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let displayFrames = ScreenMenuBarBounds.activeDisplayQuartzFrames()
        for win in list {
            guard let pid = win[kCGWindowOwnerPID as String] as? Int32,
                  ccPIDs.contains(pid),
                  let dict = win[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  bounds.width >= 100,
                  bounds.height >= 70 else {
                continue
            }
            let matchedDisplay = displayFrames.first { d in
                d.minX - 24.0 <= bounds.midX
                    && bounds.midX <= d.maxX + 24.0
                    && d.minY - 20.0 <= bounds.minY
                    && bounds.minY <= d.maxY
            }
            let localMinY = matchedDisplay.map { bounds.minY - $0.minY } ?? bounds.minY
            guard localMinY >= 14.0 && localMinY <= 220.0 else {
                continue
            }
            return true
        }
        return false
    }
}
