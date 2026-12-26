import AppKit
import CoreGraphics
import DouhuaBarCore
import Foundation

extension AppState {
    func refreshDiagnosticCaptureStatus() {
        diagnosticCaptureStatus = DiagnosticRecorder.shared.currentStatus()
    }

    func setDiagnosticCaptureEnabled(_ enabled: Bool) {
        if settings.diagnosticCaptureEnabled != enabled {
            settings.diagnosticCaptureEnabled = enabled
            saveSettings()
        }
        DiagnosticRecorder.shared.setEnabled(enabled, persistToDefaults: true)
        refreshDiagnosticCaptureStatus()
    }

    func clearDiagnosticLogs() {
        DiagnosticRecorder.shared.clearAll()
        refreshDiagnosticCaptureStatus()
        statusBannerMessage = l10n.diagClearedBanner
    }

    func openDiagnosticLogsDirectory() {
        let dir = DiagnosticRecorder.shared.logsDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func exportDiagnosticBundle(to destinationURL: URL) async -> Result<URL, Error> {
        guard !isExportingDiagnostics else {
            return .failure(DiagnosticExportError.zipMissing)
        }
        isExportingDiagnostics = true
        defer {
            isExportingDiagnostics = false
            refreshDiagnosticCaptureStatus()
        }

        let payload = await DiagnosticService.collectPayload(
            from: self,
            includeRawMenuTitles: includeRawMenuTitlesInDiagnostics
        )
        do {
            let exportedURL = try await DiagnosticService.writeAndZip(
                payload: payload,
                destinationZipURL: destinationURL
            )
            DiagnosticRecorder.shared.record(
                .export,
                "Diagnostic bundle exported",
                metadata: [
                    "file": exportedURL.lastPathComponent,
                    "catalogItems": "\(payload.catalogItems.count)",
                    "rawWindows": "\(payload.rawWindows.count)",
                    "axProcesses": "\(payload.rawAXExtras.count)"
                ]
            )
            statusBannerMessage = l10n.diagExportSuccessBanner(exportedURL.lastPathComponent)
            return .success(exportedURL)
        } catch {
            DiagnosticRecorder.shared.record(
                .export,
                level: .error,
                "Diagnostic bundle export failed",
                metadata: ["error": error.localizedDescription]
            )
            statusBannerMessage = l10n.diagExportFailedBanner(error.localizedDescription)
            return .failure(error)
        }
    }

    func buildDiagnosticRuntimeState(isoFormatter: ISO8601DateFormatter) -> DiagnosticRuntimeState {
        let geometry = effectiveLeftBarrierAndScreenMaxX()
        let activeProfile = settings.activeProfile
        return DiagnosticRuntimeState(
            isAccessibilityGranted: catalogService.hasAccessibilityPermission(prompt: false),
            isScreenRecordingPreflightGranted: CGPreflightScreenCaptureAccess(),
            isAppStateScreenRecordingGranted: isScreenRecordingGranted,
            hasMenuBarPlistAccess: systemMenuBarPrefs.hasMenuBarPlistBookmark,
            hasControlCenterPlistAccess: controlCenterVisibilityService.hasControlCenterPlistAccess,
            configuredHidingEngine: settings.hidingEngine.rawValue,
            effectiveHidingEngine: effectiveHidingEngine.rawValue,
            separatorIsNativeHidingActive: separatorEngine.isNativeHidingActive,
            separatorIsPhysicallyCollapsed: separatorEngine.isPhysicallyCollapsed,
            displayMode: "\(displayMode)",
            isFloatingBarVisible: isFloatingBarVisible,
            isMenuBarDark: isMenuBarDark,
            isSystemOverflowDetected: isSystemOverflowDetected,
            lastScanSawOverflowIndicator: catalogService.lastScanSawOverflowIndicator,
            lastOverflowIsExpanded: catalogService.lastOverflowIsExpanded,
            lastOverflowIndicatorMinX: catalogService.lastOverflowIndicatorMinX,
            automaticOverflowBundleIDs: automaticOverflowBundleIDs.sorted(),
            effectiveNotchFloorX: effectiveNotchFloorX(for: nil),
            leftBarrierX: geometry.leftBarrierX,
            screenMaxX: geometry.screenMaxX,
            separatorBoundaries: DiagnosticDividerBoundaries(separatorEngine.currentBoundaries()),
            ownStatusWindowNumbers: separatorEngine.ownStatusWindowNumbers().sorted(),
            disabledSystemItemsCount: disabledSystemItems.count,
            trailingPreferredPositionsCount: trailingPreferredPositionsCount,
            lastScanDateISO8601: lastScanDate.map { isoFormatter.string(from: $0) },
            assessmentEngine: nativeHidingService.diagnosticSnapshot(),
            controlCenterEngine: controlCenterVisibilityService.diagnosticSnapshot(),
            focusSyncState: DiagnosticFocusSyncState(
                isFocusModeActive: isFocusModeActive,
                lastObservedSystemFocusActive: lastObservedSystemFocusActive,
                lastObservedFocusTitle: DiagnosticPrivacyRedactor.redactMenuText(
                    lastObservedFocusTitle,
                    includeRaw: includeRawMenuTitlesInDiagnostics
                ),
                lastObservedFocusFallbackSymbol: lastObservedFocusFallbackSymbol,
                hasFocusGlyph: lastObservedFocusGlyph != nil
            ),
            activeProfile: DiagnosticProfileSummary(
                id: activeProfile.id.uuidString,
                name: includeRawMenuTitlesInDiagnostics ? activeProfile.name : DiagnosticPrivacyRedactor.redactMenuText(activeProfile.name, includeRaw: false),
                autoCollapseEnabled: activeProfile.autoCollapseEnabled,
                autoCollapseDelay: activeProfile.autoCollapseDelay,
                itemRuleCount: activeProfile.itemSections.count,
                itemOrderCount: activeProfile.itemOrder.count,
                groupCount: activeProfile.groups.count
            )
        )
    }

    func buildDiagnosticCatalogEntries() -> [DiagnosticCatalogEntry] {
        items.map { item in
            let snap = liveSnapshotIfAvailable(for: item)
            let liveRect = item.windowID > 0
                ? MenuBarReorderService.liveWindowBounds(for: item.windowID).map { CodableRect($0) }
                : nil
            return DiagnosticCatalogEntry(
                canonicalID: item.key.canonicalID,
                displayName: item.displayName,
                ownerName: item.ownerName,
                bundleIdentifier: item.bundleIdentifier,
                pid: item.pid,
                windowID: item.windowID,
                section: item.section.rawValue,
                isSystemItem: item.isSystemItem,
                isOffscreen: item.isOffscreen,
                isMovable: item.isMovable,
                bounds: item.bounds,
                liveWindowBounds: liveRect,
                hasLiveSnapshot: snap != nil,
                snapshotWidth: snap.map { Double($0.size.width) },
                snapshotHeight: snap.map { Double($0.size.height) },
                clickCount: currentItemClickCounts()[item.key.canonicalID] ?? 0,
                axTitle: DiagnosticPrivacyRedactor.redactPaths(in: item.axTitle),
                axDescription: DiagnosticPrivacyRedactor.redactPaths(in: item.axDescription),
                axIdentifier: item.key.axIdentifier,
                compatRequiresAssertionSuspension: AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: item.bundleIdentifier),
                compatPrefersPhysicalHIDClick: AppCompatibilityRegistry.prefersPhysicalHIDClick(bundleID: item.bundleIdentifier),
                compatIsMultiSlotStatusApp: AppCompatibilityRegistry.isMultiSlotStatusApp(bundleID: item.bundleIdentifier),
                compatShouldAvoidAutoYieldInOverflow: AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: item.bundleIdentifier)
            )
        }
    }
}
