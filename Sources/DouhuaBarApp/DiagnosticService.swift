import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import DouhuaBarCore
import Foundation
import os

struct DiagnosticDisplayInfo: Codable, Sendable {
    let index: Int
    let displayID: UInt32
    let localizedName: String
    let isMain: Bool
    let frame: CodableRect
    let visibleFrame: CodableRect
    let backingScaleFactor: Double
    let safeAreaTop: Double
    let safeAreaLeft: Double
    let safeAreaBottom: Double
    let safeAreaRight: Double
    let hasHardwareNotch: Bool
    let auxiliaryTopLeftArea: CodableRect?
    let auxiliaryTopRightArea: CodableRect?
    let computedNotchWidth: Double?
}

struct DiagnosticDeviceEnvironment: Codable, Sendable {
    let generatedAtISO8601: String
    let appBundleID: String
    let appShortVersion: String
    let appBuildVersion: String
    let architecture: String
    let isRosettaTranslated: Bool
    let pid: Int32
    let processUptimeSeconds: Double
    let physFootprintMB: Double?
    let residentMemoryMB: Double?
    let redactedBundlePath: String
    let hardwareModel: String
    let machine: String
    let cpuBrand: String
    let physicalCores: Int
    let logicalCores: Int
    let physicalMemoryGB: Double
    let thermalState: String
    let isLowPowerModeEnabled: Bool
    let operatingSystemVersionString: String
    let kernelOSVersion: String
    let productVersion: String
    let productBuildVersion: String
    let localeIdentifier: String
    let preferredLanguages: [String]
    let timeZoneIdentifier: String
    let appLanguageSetting: String
    let menuBarAutoHide: Bool
    let screensHaveSeparateSpaces: Bool
    let isMenuBarAgentRunning: Bool
    let isSkyLightBridgeAvailable: Bool
    let isMenuBarClientCoreAvailable: Bool
    let displays: [DiagnosticDisplayInfo]
}

struct DiagnosticFocusSyncState: Codable, Sendable {
    let isFocusModeActive: Bool
    let lastObservedSystemFocusActive: Bool
    let lastObservedFocusTitle: String
    let lastObservedFocusFallbackSymbol: String
    let hasFocusGlyph: Bool
}

struct DiagnosticProfileSummary: Codable, Sendable {
    let id: String
    let name: String
    let autoCollapseEnabled: Bool
    let autoCollapseDelay: Double
    let itemRuleCount: Int
    let itemOrderCount: Int
    let groupCount: Int
}

struct DiagnosticDividerBoundaries: Codable, Sendable {
    let hiddenDividerMaxX: Double?
    let hiddenDividerMinX: Double?
    let alwaysHiddenDividerMaxX: Double?
    let alwaysHiddenDividerMinX: Double?
    let mainToggleMinX: Double?

    init(_ raw: DividerBoundaries) {
        self.hiddenDividerMaxX = raw.hiddenDividerMaxX
        self.hiddenDividerMinX = raw.hiddenDividerMinX
        self.alwaysHiddenDividerMaxX = raw.alwaysHiddenDividerMaxX
        self.alwaysHiddenDividerMinX = raw.alwaysHiddenDividerMinX
        self.mainToggleMinX = raw.mainToggleMinX
    }
}

struct DiagnosticRuntimeState: Codable, Sendable {
    let isAccessibilityGranted: Bool
    let isScreenRecordingPreflightGranted: Bool
    let isAppStateScreenRecordingGranted: Bool
    let hasMenuBarPlistAccess: Bool
    let hasControlCenterPlistAccess: Bool
    let configuredHidingEngine: String
    let effectiveHidingEngine: String
    let separatorIsNativeHidingActive: Bool
    let separatorIsPhysicallyCollapsed: Bool
    let displayMode: String
    let isFloatingBarVisible: Bool
    let isMenuBarDark: Bool
    let isSystemOverflowDetected: Bool
    let lastScanSawOverflowIndicator: Bool
    let lastOverflowIsExpanded: Bool
    let lastOverflowIndicatorMinX: Double?
    let automaticOverflowBundleIDs: [String]
    let effectiveNotchFloorX: Double
    let leftBarrierX: Double?
    let screenMaxX: Double?
    let separatorBoundaries: DiagnosticDividerBoundaries
    let ownStatusWindowNumbers: [UInt32]
    let disabledSystemItemsCount: Int
    let trailingPreferredPositionsCount: Int
    let lastScanDateISO8601: String?
    let assessmentEngine: NativeAssessmentHidingService.AssessmentEngineDiagnosticSnapshot
    let controlCenterEngine: ControlCenterVisibilityService.ControlCenterEngineDiagnosticSnapshot
    let focusSyncState: DiagnosticFocusSyncState
    let activeProfile: DiagnosticProfileSummary
}

struct DiagnosticCatalogEntry: Codable, Sendable {
    let canonicalID: String
    let displayName: String
    let ownerName: String
    let bundleIdentifier: String
    let pid: Int32
    let windowID: UInt32
    let section: String
    let isSystemItem: Bool
    let isOffscreen: Bool
    let isMovable: Bool
    let bounds: CodableRect
    let liveWindowBounds: CodableRect?
    let hasLiveSnapshot: Bool
    let snapshotWidth: Double?
    let snapshotHeight: Double?
    let clickCount: Int
    let axTitle: String
    let axDescription: String
    let axIdentifier: String
    let compatRequiresAssertionSuspension: Bool
    let compatPrefersPhysicalHIDClick: Bool
    let compatIsMultiSlotStatusApp: Bool
    let compatShouldAvoidAutoYieldInOverflow: Bool
}

struct DiagnosticRawMenuBarWindow: Codable, Sendable {
    let windowID: UInt32
    let ownerPID: Int32
    let ownerName: String
    let bundleID: String
    let redactedWindowName: String
    let layer: Int
    let bounds: CodableRect
    let alpha: Double
    let isOnscreen: Bool
    let inCGSMenuBarList: Bool
}

struct DiagnosticAXExtraChild: Codable, Sendable {
    let role: String
    let subrole: String
    let axIdentifier: String
    let redactedTitle: String
    let redactedDescription: String
    let redactedHelp: String
    let position: CodableRect?
    let isEnabled: Bool?
}

struct DiagnosticAXProcessExtras: Codable, Sendable {
    let pid: Int32
    let bundleID: String
    let localizedName: String
    let axStatus: String
    let children: [DiagnosticAXExtraChild]
}

struct DiagnosticRunningAppInfo: Codable, Sendable {
    let pid: Int32
    let bundleID: String
    let localizedName: String
    let activationPolicy: String
    let instanceCount: Int
    let launchDateISO8601: String?
    let redactedBundlePath: String
}

struct DiagnosticSnapshotPayload: Sendable {
    let includeRawMenuTitles: Bool
    let bundleFolderName: String
    let deviceEnv: DiagnosticDeviceEnvironment
    let runtimeState: DiagnosticRuntimeState
    let catalogItems: [DiagnosticCatalogEntry]
    let rawWindows: [DiagnosticRawMenuBarWindow]
    let cgsMenuBarWindowIDCount: Int?
    let rawAXExtras: [DiagnosticAXProcessExtras]
    let axExtrasNote: String
    let runningApps: [DiagnosticRunningAppInfo]
    let sanitizedSettings: DouhuaBarSettings
    let trackedAppsSummary: [ControlCenterVisibilityService.TrackedAppDiagnosticEntry]?
    let appSupportDirectoryURL: URL
}

enum DiagnosticExportError: LocalizedError {
    case dittoFailed(Int32, String)
    case zipMissing

    var errorDescription: String? {
        switch self {
        case .dittoFailed(let code, let detail):
            return detail.isEmpty ? "ditto exited with code \(code)" : "ditto exited with code \(code): \(detail)"
        case .zipMissing:
            return "Exported zip archive was not created"
        }
    }
}

enum DiagnosticService {
    private static let launchDate = Date()

    @MainActor
    static func collectPayload(from appState: AppState, includeRawMenuTitles: Bool = false) async -> DiagnosticSnapshotPayload {
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let stampFormatter = DateFormatter()
        stampFormatter.locale = Locale(identifier: "en_US_POSIX")
        stampFormatter.dateFormat = "yyyyMMdd-HHmmss"
        let bundleFolderName = "DouhuaBar-Diagnostics-\(stampFormatter.string(from: now))"

        let itemsSnapshot = appState.items
        let appEntriesSnapshot = Array(RunningAppCache.shared.entriesByPID.values)
        let entriesByPIDSnapshot = RunningAppCache.shared.entriesByPID
        let entriesByBundleLowerSnapshot = RunningAppCache.shared.entriesByBundleLower

        let offMain = await withCheckedContinuation { (continuation: CheckedContinuation<(
            windows: [DiagnosticRawMenuBarWindow],
            cgsCount: Int?,
            axEntries: [DiagnosticAXProcessExtras],
            axNote: String
        ), Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let rawWindowsResult = collectRawMenuBarWindows(
                    includeRawMenuTitles: includeRawMenuTitles,
                    entriesByPID: entriesByPIDSnapshot
                )
                let axResult = collectRawAXExtras(
                    from: itemsSnapshot,
                    rawWindows: rawWindowsResult.rows,
                    includeRawMenuTitles: includeRawMenuTitles,
                    entriesByPID: entriesByPIDSnapshot,
                    entriesByBundleLower: entriesByBundleLowerSnapshot
                )
                continuation.resume(returning: (
                    rawWindowsResult.rows,
                    rawWindowsResult.cgsCount,
                    axResult.entries,
                    axResult.note
                ))
            }
        }
        let rawWindowsResult = (rows: offMain.windows, cgsCount: offMain.cgsCount)
        let axResult = (entries: offMain.axEntries, note: offMain.axNote)
        let runningApps = collectRelevantRunningApps(
            catalogItems: itemsSnapshot,
            rawWindows: rawWindowsResult.rows,
            allEntries: appEntriesSnapshot
        )

        let deviceEnv = collectDeviceEnvironment(generatedAtISO: iso.string(from: now), appState: appState)
        let runtimeState = appState.buildDiagnosticRuntimeState(isoFormatter: iso)
        let catalogEntries = appState.buildDiagnosticCatalogEntries().map { entry in
            DiagnosticCatalogEntry(
                canonicalID: DiagnosticPrivacyRedactor.redactCanonicalID(entry.canonicalID, includeRaw: includeRawMenuTitles),
                displayName: DiagnosticPrivacyRedactor.redactMenuText(entry.displayName, includeRaw: includeRawMenuTitles),
                ownerName: entry.ownerName,
                bundleIdentifier: entry.bundleIdentifier,
                pid: entry.pid,
                windowID: entry.windowID,
                section: entry.section,
                isSystemItem: entry.isSystemItem,
                isOffscreen: entry.isOffscreen,
                isMovable: entry.isMovable,
                bounds: entry.bounds,
                liveWindowBounds: entry.liveWindowBounds,
                hasLiveSnapshot: entry.hasLiveSnapshot,
                snapshotWidth: entry.snapshotWidth,
                snapshotHeight: entry.snapshotHeight,
                clickCount: entry.clickCount,
                axTitle: DiagnosticPrivacyRedactor.redactMenuText(entry.axTitle, includeRaw: includeRawMenuTitles),
                axDescription: DiagnosticPrivacyRedactor.redactMenuText(entry.axDescription, includeRaw: includeRawMenuTitles),
                axIdentifier: DiagnosticPrivacyRedactor.redactMenuText(entry.axIdentifier, includeRaw: includeRawMenuTitles),
                compatRequiresAssertionSuspension: entry.compatRequiresAssertionSuspension,
                compatPrefersPhysicalHIDClick: entry.compatPrefersPhysicalHIDClick,
                compatIsMultiSlotStatusApp: entry.compatIsMultiSlotStatusApp,
                compatShouldAvoidAutoYieldInOverflow: entry.compatShouldAvoidAutoYieldInOverflow
            )
        }
        let sanitizedSettings = DiagnosticPrivacyRedactor.sanitizedSettings(
            appState.settingsSnapshotForPersistence(),
            includeRawMenuTitles: includeRawMenuTitles
        )
        let trackedSummary = appState.hasControlCenterPlistAccess
            ? appState.controlCenterVisibilityService.readTrackedApplicationsDiagnosticSummary()
            : nil

        return DiagnosticSnapshotPayload(
            includeRawMenuTitles: includeRawMenuTitles,
            bundleFolderName: bundleFolderName,
            deviceEnv: deviceEnv,
            runtimeState: runtimeState,
            catalogItems: catalogEntries,
            rawWindows: rawWindowsResult.rows,
            cgsMenuBarWindowIDCount: rawWindowsResult.cgsCount,
            rawAXExtras: axResult.entries,
            axExtrasNote: axResult.note,
            runningApps: runningApps,
            sanitizedSettings: sanitizedSettings,
            trackedAppsSummary: trackedSummary,
            appSupportDirectoryURL: appState.store.fileURL.deletingLastPathComponent()
        )
    }

    static func defaultExportZipURL(logsDirectoryURL: URL) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let exportsDir = logsDirectoryURL.appendingPathComponent("Exports", isDirectory: true)
        return exportsDir.appendingPathComponent("DouhuaBar-Diagnostics-\(formatter.string(from: Date())).zip", isDirectory: false)
    }

    private static let exportQueue = DispatchQueue(label: "com.douhuabar.diagnostics.export", qos: .userInitiated)

    static func writeAndZip(
        payload: DiagnosticSnapshotPayload,
        destinationZipURL: URL
    ) async throws -> URL {
        let rawTraceEvents = DiagnosticRecorder.shared.exportEventsSnapshot(maxCount: 5000)
        let traceEvents = rawTraceEvents.map {
            DiagnosticPrivacyRedactor.sanitizedTraceEvent($0, includeRawMenuTitles: payload.includeRawMenuTitles)
        }

        return try await withCheckedThrowingContinuation { continuation in
            exportQueue.async {
                do {
                    let fm = FileManager.default
                    let stagingRoot = fm.temporaryDirectory
                        .appendingPathComponent("douhuabar-diag-\(UUID().uuidString)", isDirectory: true)
                    let bundleDir = stagingRoot.appendingPathComponent(payload.bundleFolderName, isDirectory: true)
                    let persistenceDir = bundleDir.appendingPathComponent("persistence", isDirectory: true)

                    defer {
                        try? fm.removeItem(at: stagingRoot)
                    }

                    try fm.createDirectory(at: persistenceDir, withIntermediateDirectories: true)

                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

                    func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
                        let data = try encoder.encode(value)
                        try data.write(to: url, options: .atomic)
                    }

                    try writeJSON(payload.deviceEnv, to: bundleDir.appendingPathComponent("device-and-environment.json"))
                    try writeJSON(payload.runtimeState, to: bundleDir.appendingPathComponent("runtime-state.json"))
                    try writeJSON(payload.catalogItems, to: bundleDir.appendingPathComponent("catalog-items.json"))

                    struct RawWindowEnvelope: Codable {
                        let cgsMenuBarWindowIDCount: Int?
                        let windowCount: Int
                        let windows: [DiagnosticRawMenuBarWindow]
                    }
                    try writeJSON(
                        RawWindowEnvelope(
                            cgsMenuBarWindowIDCount: payload.cgsMenuBarWindowIDCount,
                            windowCount: payload.rawWindows.count,
                            windows: payload.rawWindows
                        ),
                        to: bundleDir.appendingPathComponent("raw-menubar-windows.json")
                    )

                    struct RawAXEnvelope: Codable {
                        let note: String
                        let processCount: Int
                        let processes: [DiagnosticAXProcessExtras]
                    }
                    try writeJSON(
                        RawAXEnvelope(
                            note: payload.axExtrasNote,
                            processCount: payload.rawAXExtras.count,
                            processes: payload.rawAXExtras
                        ),
                        to: bundleDir.appendingPathComponent("raw-ax-menubar-extras.json")
                    )

                    try writeJSON(payload.runningApps, to: bundleDir.appendingPathComponent("running-menubar-apps.json"))

                    // Trace JSONL & formatted human-readable trace.log
                    let compactEncoder = JSONEncoder()
                    compactEncoder.outputFormatting = [.sortedKeys]
                    var jsonlLines: [String] = []
                    jsonlLines.reserveCapacity(traceEvents.count)
                    var formattedLines: [String] = []
                    formattedLines.reserveCapacity(traceEvents.count)
                    for event in traceEvents {
                        if let data = try? compactEncoder.encode(event),
                           let str = String(data: data, encoding: .utf8) {
                            jsonlLines.append(str)
                        }
                        formattedLines.append(event.formattedLine())
                    }
                    let jsonlContent = jsonlLines.joined(separator: "\n") + (jsonlLines.isEmpty ? "" : "\n")
                    try jsonlContent.write(
                        to: bundleDir.appendingPathComponent("trace-events.jsonl"),
                        atomically: true,
                        encoding: .utf8
                    )
                    let formattedContent = formattedLines.isEmpty
                        ? "(No trace events recorded yet. Toggle diagnostic capture ON before reproducing the issue.)\n"
                        : formattedLines.joined(separator: "\n") + "\n"
                    try formattedContent.write(
                        to: bundleDir.appendingPathComponent("trace.log"),
                        atomically: true,
                        encoding: .utf8
                    )

                    // Persistence artifacts (redacted, read-only)
                    try writeJSON(
                        payload.sanitizedSettings,
                        to: persistenceDir.appendingPathComponent("config.sanitized.json")
                    )
                    copyRedactedTextIfExists(
                        from: payload.appSupportDirectoryURL.appendingPathComponent("compatibilityVisibilityJournal.json"),
                        to: persistenceDir.appendingPathComponent("compatibilityVisibilityJournal.json")
                    )
                    copyRedactedTopologyIfExists(
                        from: payload.appSupportDirectoryURL.appendingPathComponent("knownItemsTopology.v1.json"),
                        to: persistenceDir.appendingPathComponent("knownItemsTopology.v1.json"),
                        includeRawMenuTitles: payload.includeRawMenuTitles
                    )
                    let iconCacheDir = payload.appSupportDirectoryURL.appendingPathComponent("IconCache", isDirectory: true)
                    let v11Index = iconCacheDir.appendingPathComponent("index.v11.json")
                    let v10Index = iconCacheDir.appendingPathComponent("index.v10.json")
                    let chosenIndex = fm.fileExists(atPath: v11Index.path) ? v11Index : v10Index
                    copyRedactedIconCacheIndexIfExists(
                        from: chosenIndex,
                        to: persistenceDir.appendingPathComponent("icon-cache-index.json"),
                        includeRawMenuTitles: payload.includeRawMenuTitles
                    )
                    if let trackedSummary = payload.trackedAppsSummary {
                        try writeJSON(
                            trackedSummary,
                            to: persistenceDir.appendingPathComponent("controlcenter-tracked-summary.json")
                        )
                    }

                    // Recent macOS Unified Logs (bounded timeout + 1.5 MB tail cap, redacted)
                    let unifiedLogText = collectUnifiedLogs(timeoutSeconds: 4.0, maxBytes: 1_500_000)
                    try unifiedLogText.write(
                        to: bundleDir.appendingPathComponent("system-unified-log.txt"),
                        atomically: true,
                        encoding: .utf8
                    )

                    // Human-readable summary report
                    let summary = buildSummaryMarkdown(payload: payload, traceEvents: traceEvents)
                    try summary.write(
                        to: bundleDir.appendingPathComponent("summary.md"),
                        atomically: true,
                        encoding: .utf8
                    )

                    // Package with ditto
                    let destDir = destinationZipURL.deletingLastPathComponent()
                    try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                    var isDirectory: ObjCBool = false
                    if fm.fileExists(atPath: destinationZipURL.path, isDirectory: &isDirectory) {
                        guard !isDirectory.boolValue, destinationZipURL.pathExtension.lowercased() == "zip" else {
                            throw CocoaError(.fileWriteInvalidFileName)
                        }
                        try fm.removeItem(at: destinationZipURL)
                    }

                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    proc.arguments = [
                        "-c", "-k", "--sequesterRsrc", "--keepParent",
                        bundleDir.path,
                        destinationZipURL.path
                    ]
                    let errPipe = Pipe()
                    proc.standardError = errPipe
                    try proc.run()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0 else {
                        let errText = String(data: errData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        throw DiagnosticExportError.dittoFailed(proc.terminationStatus, DiagnosticPrivacyRedactor.redactPaths(in: errText))
                    }
                    guard fm.fileExists(atPath: destinationZipURL.path) else {
                        throw DiagnosticExportError.zipMissing
                    }
                    continuation.resume(returning: destinationZipURL)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Device & Display Collection

    @MainActor
    private static func collectDeviceEnvironment(
        generatedAtISO: String,
        appState: AppState
    ) -> DiagnosticDeviceEnvironment {
        let info = Bundle.main.infoDictionary ?? [:]
        let processInfo = ProcessInfo.processInfo

        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif

        let isRosetta = sysctlInt("sysctl.proc_translated") == 1
        let memUsage = currentMemoryUsageMB()
        let sysVersionPlist = NSDictionary(contentsOfFile: "/System/Library/CoreServices/SystemVersion.plist")
        let productVersion = sysVersionPlist?["ProductVersion"] as? String ?? processInfo.operatingSystemVersionString
        let productBuildVersion = sysVersionPlist?["ProductBuildVersion"] as? String ?? sysctlString("kern.osversion")
        let menuBarAutoHide = (UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["_HIHideMenuBar"] as? Bool) ?? false

        let thermalName: String
        switch processInfo.thermalState {
        case .nominal: thermalName = "nominal"
        case .fair: thermalName = "fair"
        case .serious: thermalName = "serious"
        case .critical: thermalName = "critical"
        @unknown default: thermalName = "unknown"
        }

        let displays: [DiagnosticDisplayInfo] = NSScreen.screens.enumerated().map { idx, screen in
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let safeInsets = screen.safeAreaInsets
            let auxLeft = screen.auxiliaryTopLeftArea.map { CodableRect($0) }
            let auxRight = screen.auxiliaryTopRightArea.map { CodableRect($0) }
            let notchWidth: Double? = {
                guard let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea else { return nil }
                let gap = Double(r.minX - l.maxX)
                return gap > 0 ? gap : nil
            }()
            return DiagnosticDisplayInfo(
                index: idx,
                displayID: displayID,
                localizedName: screen.localizedName,
                isMain: screen == NSScreen.main,
                frame: CodableRect(screen.frame),
                visibleFrame: CodableRect(screen.visibleFrame),
                backingScaleFactor: Double(screen.backingScaleFactor),
                safeAreaTop: Double(safeInsets.top),
                safeAreaLeft: Double(safeInsets.left),
                safeAreaBottom: Double(safeInsets.bottom),
                safeAreaRight: Double(safeInsets.right),
                hasHardwareNotch: safeInsets.top > 0 || (notchWidth ?? 0) > 0,
                auxiliaryTopLeftArea: auxLeft,
                auxiliaryTopRightArea: auxRight,
                computedNotchWidth: notchWidth
            )
        }

        let isMenuBarAgentRunning = RunningAppCache.shared.entriesByBundleLower["com.apple.menubaragent"] != nil

        return DiagnosticDeviceEnvironment(
            generatedAtISO8601: generatedAtISO,
            appBundleID: Bundle.main.bundleIdentifier ?? "com.douhuabar.app",
            appShortVersion: info["CFBundleShortVersionString"] as? String ?? "unknown",
            appBuildVersion: info["CFBundleVersion"] as? String ?? "unknown",
            architecture: arch,
            isRosettaTranslated: isRosetta,
            pid: processInfo.processIdentifier,
            processUptimeSeconds: max(0.0, Date().timeIntervalSince(launchDate)),
            physFootprintMB: memUsage.physFootprintMB,
            residentMemoryMB: memUsage.residentMB,
            redactedBundlePath: DiagnosticPrivacyRedactor.redactPaths(in: Bundle.main.bundlePath),
            hardwareModel: sysctlString("hw.model"),
            machine: sysctlString("hw.machine"),
            cpuBrand: sysctlString("machdep.cpu.brand_string"),
            physicalCores: sysctlInt("hw.physicalcpu"),
            logicalCores: sysctlInt("hw.logicalcpu"),
            physicalMemoryGB: Double(processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0),
            thermalState: thermalName,
            isLowPowerModeEnabled: processInfo.isLowPowerModeEnabled,
            operatingSystemVersionString: processInfo.operatingSystemVersionString,
            kernelOSVersion: sysctlString("kern.osversion"),
            productVersion: productVersion,
            productBuildVersion: productBuildVersion,
            localeIdentifier: Locale.current.identifier,
            preferredLanguages: Locale.preferredLanguages,
            timeZoneIdentifier: TimeZone.current.identifier,
            appLanguageSetting: appState.settings.language.rawValue,
            menuBarAutoHide: menuBarAutoHide,
            screensHaveSeparateSpaces: NSScreen.screensHaveSeparateSpaces,
            isMenuBarAgentRunning: isMenuBarAgentRunning,
            isSkyLightBridgeAvailable: WindowServerBridge.isAvailable,
            isMenuBarClientCoreAvailable: NativeAssessmentHidingService.isAvailable,
            displays: displays
        )
    }

    // MARK: - WindowServer & AX Raw Dumps

    private nonisolated static func collectRawMenuBarWindows(
        includeRawMenuTitles: Bool,
        entriesByPID: [Int32: RunningAppCache.Entry]
    ) -> (rows: [DiagnosticRawMenuBarWindow], cgsCount: Int?) {
        let cgsIDs = WindowServerBridge.fetchMenuBarWindowIDs()
        let cgsSet = Set(cgsIDs ?? [])
        let infoList = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        var rows: [DiagnosticRawMenuBarWindow] = []
        rows.reserveCapacity(128)

        for info in infoList {
            let windowID = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
            let windowName = (info[kCGWindowName as String] as? String) ?? ""
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            let isOnscreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? false

            var rect = CGRect.zero
            if let boundsDict = info[kCGWindowBounds as String] as? NSDictionary {
                _ = CGRectMakeWithDictionaryRepresentation(boundsDict, &rect)
            }

            let lowerOwner = ownerName.lowercased()
            let bundleID = entriesByPID[ownerPID]?.bundleIdentifier ?? RunningAppCache.bundleID(forPID: ownerPID) ?? ""
            let lowerBundle = bundleID.lowercased()
            let inCGS = cgsSet.contains(windowID)
            let isInterestingOwner = lowerOwner.contains("control")
                || lowerOwner.contains("menubaragent")
                || lowerOwner.contains("focus")
                || lowerOwner.contains("systemuiserver")
                || lowerBundle == "com.apple.controlcenter"
                || lowerBundle == "com.apple.menubaragent"
                || lowerBundle == "com.apple.focus"
                || lowerBundle == "com.apple.systemuiserver"
            let isMenuBarBand = rect.minY <= 60.0 && rect.height > 0.0 && rect.height <= 64.0

            guard inCGS || layer == 25 || layer == 101 || isInterestingOwner || isMenuBarBand else {
                continue
            }

            rows.append(
                DiagnosticRawMenuBarWindow(
                    windowID: windowID,
                    ownerPID: ownerPID,
                    ownerName: ownerName,
                    bundleID: bundleID,
                    redactedWindowName: DiagnosticPrivacyRedactor.redactMenuText(windowName, includeRaw: includeRawMenuTitles),
                    layer: layer,
                    bounds: CodableRect(rect),
                    alpha: alpha,
                    isOnscreen: isOnscreen,
                    inCGSMenuBarList: inCGS
                )
            )
        }

        rows.sort { lhs, rhs in
            if lhs.layer != rhs.layer { return lhs.layer < rhs.layer }
            if lhs.bounds.x != rhs.bounds.x { return lhs.bounds.x < rhs.bounds.x }
            return lhs.windowID < rhs.windowID
        }
        return (rows, cgsIDs?.count)
    }

    private nonisolated static func collectRawAXExtras(
        from catalogItems: [MenuBarItemSnapshot],
        rawWindows: [DiagnosticRawMenuBarWindow],
        includeRawMenuTitles: Bool,
        entriesByPID: [Int32: RunningAppCache.Entry],
        entriesByBundleLower: [String: RunningAppCache.Entry]
    ) -> (entries: [DiagnosticAXProcessExtras], note: String) {
        guard AXIsProcessTrusted() else {
            return ([], "Skipped: Accessibility permission not granted (no prompt triggered).")
        }

        var pids = Set<Int32>()
        for item in catalogItems where item.pid > 0 {
            pids.insert(item.pid)
        }
        for row in rawWindows where row.ownerPID > 0 && (row.layer == 25 || row.layer == 101 || row.inCGSMenuBarList) {
            pids.insert(row.ownerPID)
        }
        for key in ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.focus", "com.apple.menubaragent"] {
            if let entry = entriesByBundleLower[key], entry.pid > 0 {
                pids.insert(entry.pid)
            }
        }

        let sortedPIDs = pids.sorted()
        var out: [DiagnosticAXProcessExtras] = []
        out.reserveCapacity(sortedPIDs.count)

        for pid in sortedPIDs {
            let appEntry = entriesByPID[pid]
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.25)

            var extrasRef: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(appElement, "AXExtrasMenuBar" as CFString, &extrasRef)
            guard err == .success, let extrasRef, CFGetTypeID(extrasRef) == AXUIElementGetTypeID() else {
                if err != .noValue && err != .attributeUnsupported {
                    out.append(
                        DiagnosticAXProcessExtras(
                            pid: pid,
                            bundleID: appEntry?.bundleIdentifier ?? "",
                            localizedName: appEntry?.localizedName ?? "",
                            axStatus: "error_\(err.rawValue)",
                            children: []
                        )
                    )
                }
                continue
            }

            let extrasElement = extrasRef as! AXUIElement
            AXUIElementSetMessagingTimeout(extrasElement, 0.25)
            var childrenRef: CFTypeRef?
            let childErr = AXUIElementCopyAttributeValue(extrasElement, kAXChildrenAttribute as CFString, &childrenRef)
            guard childErr == .success, let axChildren = childrenRef as? [AXUIElement] else {
                out.append(
                    DiagnosticAXProcessExtras(
                        pid: pid,
                        bundleID: appEntry?.bundleIdentifier ?? "",
                        localizedName: appEntry?.localizedName ?? "",
                        axStatus: "children_error_\(childErr.rawValue)",
                        children: []
                    )
                )
                continue
            }

            var childRows: [DiagnosticAXExtraChild] = []
            childRows.reserveCapacity(axChildren.count)
            for child in axChildren {
                AXUIElementSetMessagingTimeout(child, 0.15)
                let role = copyAXString(child, attr: kAXRoleAttribute)
                let subrole = copyAXString(child, attr: kAXSubroleAttribute)
                let identifier = copyAXString(child, attr: kAXIdentifierAttribute)
                let title = DiagnosticPrivacyRedactor.redactMenuText(copyAXString(child, attr: kAXTitleAttribute), includeRaw: includeRawMenuTitles)
                let desc = DiagnosticPrivacyRedactor.redactMenuText(copyAXString(child, attr: kAXDescriptionAttribute), includeRaw: includeRawMenuTitles)
                let help = DiagnosticPrivacyRedactor.redactMenuText(copyAXString(child, attr: kAXHelpAttribute), includeRaw: includeRawMenuTitles)
                let frame = copyAXFrame(child)
                let enabled = copyAXBool(child, attr: kAXEnabledAttribute)
                childRows.append(
                    DiagnosticAXExtraChild(
                        role: role,
                        subrole: subrole,
                        axIdentifier: identifier,
                        redactedTitle: title,
                        redactedDescription: desc,
                        redactedHelp: help,
                        position: frame,
                        isEnabled: enabled
                    )
                )
            }

            out.append(
                DiagnosticAXProcessExtras(
                    pid: pid,
                    bundleID: appEntry?.bundleIdentifier ?? "",
                    localizedName: appEntry?.localizedName ?? "",
                    axStatus: "ok",
                    children: childRows
                )
            )
        }

        return (out, "Collected from \(out.count) processes with AXExtrasMenuBar access or non-trivial status.")
    }

    private static func collectRelevantRunningApps(
        catalogItems: [MenuBarItemSnapshot],
        rawWindows: [DiagnosticRawMenuBarWindow],
        allEntries: [RunningAppCache.Entry]
    ) -> [DiagnosticRunningAppInfo] {
        var relevantPIDs = Set<Int32>()
        var catalogBundlesLower = Set<String>()
        for item in catalogItems {
            if item.pid > 0 { relevantPIDs.insert(item.pid) }
            if !item.bundleIdentifier.isEmpty { catalogBundlesLower.insert(item.bundleIdentifier.lowercased()) }
        }
        for row in rawWindows where row.ownerPID > 0 {
            relevantPIDs.insert(row.ownerPID)
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var instanceCounts: [String: Int] = [:]
        for entry in allEntries {
            if let bid = entry.bundleIdentifier?.lowercased(), !bid.isEmpty, entry.activationPolicy != .prohibited {
                instanceCounts[bid, default: 0] += 1
            }
        }

        var rows: [DiagnosticRunningAppInfo] = []
        for entry in allEntries {
            let bid = entry.bundleIdentifier ?? ""
            let bidLower = bid.lowercased()
            let isCompanionOfCatalogItem = !bidLower.isEmpty && catalogBundlesLower.contains {
                BundleIdentityMatcher.isDirectCompanionHelper($0, bidLower)
            }
            guard relevantPIDs.contains(entry.pid) || isCompanionOfCatalogItem else { continue }
            let policyName: String
            switch entry.activationPolicy {
            case .regular: policyName = "regular"
            case .accessory: policyName = "accessory"
            case .prohibited: policyName = "prohibited"
            @unknown default: policyName = "unknown"
            }
            rows.append(
                DiagnosticRunningAppInfo(
                    pid: entry.pid,
                    bundleID: bid,
                    localizedName: entry.localizedName ?? "",
                    activationPolicy: policyName,
                    instanceCount: bid.isEmpty ? 1 : (instanceCounts[bid.lowercased()] ?? 1),
                    launchDateISO8601: entry.launchDate.map { iso.string(from: $0) },
                    redactedBundlePath: DiagnosticPrivacyRedactor.redactPaths(in: entry.bundlePath ?? "")
                )
            )
        }
        rows.sort { lhs, rhs in
            if lhs.bundleID != rhs.bundleID { return lhs.bundleID < rhs.bundleID }
            return lhs.pid < rhs.pid
        }
        return rows
    }

    // MARK: - Unified Log Tailer (Bounded Timeout + Size Cap)

    private static func collectUnifiedLogs(timeoutSeconds: TimeInterval, maxBytes: Int) -> String {
        let logURL = URL(fileURLWithPath: "/usr/bin/log")
        guard FileManager.default.isExecutableFile(atPath: logURL.path) else {
            return "(Skipped: /usr/bin/log not executable on this system.)\n"
        }

        let proc = Process()
        proc.executableURL = logURL
        proc.arguments = [
            "show",
            "--last", "15m",
            "--predicate", #"process == "DouhuaBar" OR process == "MenuBarAgent""#,
            "--info",
            "--style", "compact"
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let group = DispatchGroup()
        let outBox = OSAllocatedUnfairLock<Data>(initialState: Data())
        let errBox = OSAllocatedUnfairLock<Data>(initialState: Data())

        do {
            try proc.run()
        } catch {
            return "(Skipped: failed to launch /usr/bin/log: \(DiagnosticPrivacyRedactor.redactPaths(in: error.localizedDescription)))\n"
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            outBox.withLock { $0 = chunk }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            errBox.withLock { $0 = chunk }
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var didTimeout = false
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            didTimeout = true
            proc.terminate()
            Thread.sleep(forTimeInterval: 0.15)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        proc.waitUntilExit()
        _ = group.wait(timeout: .now() + 1.0)

        let capturedOut = outBox.withLock { $0 }
        let capturedErr = errBox.withLock { $0 }

        if capturedOut.isEmpty {
            let errText = String(data: capturedErr, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if didTimeout {
                return "(Unified log collection timed out after \(Int(timeoutSeconds))s.)\n"
            }
            if !errText.isEmpty {
                return "(Unified log unavailable: \(DiagnosticPrivacyRedactor.redactPaths(in: errText)))\n"
            }
            return "(No Unified Log entries matched in the last 15 minutes.)\n"
        }

        let tailSlice: Data
        let wasTruncated: Bool
        if capturedOut.count > maxBytes {
            tailSlice = capturedOut.suffix(maxBytes)
            wasTruncated = true
        } else {
            tailSlice = capturedOut
            wasTruncated = false
        }

        var text = String(decoding: tailSlice, as: UTF8.self)
        if wasTruncated {
            text = "(Truncated to last \(maxBytes) bytes)\n" + text
        }
        if didTimeout {
            text += "\n(Note: /usr/bin/log timed out after \(Int(timeoutSeconds))s; output may be partial.)\n"
        }
        return DiagnosticPrivacyRedactor.redactPaths(in: text)
    }

    // MARK: - Summary Markdown

    private static func buildSummaryMarkdown(
        payload: DiagnosticSnapshotPayload,
        traceEvents: [DiagnosticTraceEvent]
    ) -> String {
        let env = payload.deviceEnv
        let rt = payload.runtimeState
        var lines: [String] = []
        lines.append("# Douhua Bar Diagnostic Summary")
        lines.append("")
        lines.append("- **Generated**: \(env.generatedAtISO8601)")
        lines.append("- **App Version**: \(env.appShortVersion) (Build \(env.appBuildVersion)) · `\(env.appBundleID)`")
        lines.append("- **macOS**: \(env.productVersion) (\(env.productBuildVersion)) · Kernel `\(env.kernelOSVersion)`")
        lines.append("- **Hardware**: `\(env.hardwareModel)` · \(env.cpuBrand) · \(env.architecture)\(env.isRosettaTranslated ? " (Rosetta)" : "") · \(env.physicalCores)C/\(env.logicalCores)T · \(String(format: "%.1f", env.physicalMemoryGB)) GB RAM")
        lines.append("- **App Footprint**: \(env.physFootprintMB.map { String(format: "%.1f MB", $0) } ?? "n/a") (RSS \(env.residentMemoryMB.map { String(format: "%.1f MB", $0) } ?? "n/a")) · Uptime \(Int(env.processUptimeSeconds))s")
        lines.append("- **Locale / Menu Bar**: `\(env.localeIdentifier)` · AppLang `\(env.appLanguageSetting)` · AutoHide=\(env.menuBarAutoHide) · SeparateSpaces=\(env.screensHaveSeparateSpaces) · MenuBarAgent=\(env.isMenuBarAgentRunning)")
        lines.append("- **Bridges**: SkyLight=\(env.isSkyLightBridgeAvailable) · MenuBarClientCore=\(env.isMenuBarClientCoreAvailable)")
        lines.append("")
        lines.append("## Displays & Notch Geometry")
        lines.append("| # | Name | Main | Frame | Visible | Scale | Notch | NotchW | SafeTop |")
        lines.append("|---|------|------|-------|---------|-------|-------|--------|---------|")
        for d in env.displays {
            let f = "\(Int(d.frame.x)),\(Int(d.frame.y)) \(Int(d.frame.width))x\(Int(d.frame.height))"
            let v = "\(Int(d.visibleFrame.x)),\(Int(d.visibleFrame.y)) \(Int(d.visibleFrame.width))x\(Int(d.visibleFrame.height))"
            let nw = d.computedNotchWidth.map { "\(Int($0))pt" } ?? "-"
            lines.append("| \(d.index) | \(d.localizedName) | \(d.isMain ? "yes" : "no") | \(f) | \(v) | \(d.backingScaleFactor)x | \(d.hasHardwareNotch ? "yes" : "no") | \(nw) | \(Int(d.safeAreaTop))pt |")
        }
        lines.append("")
        lines.append("## Permissions & Engine State")
        lines.append("- **Accessibility**: \(rt.isAccessibilityGranted)")
        lines.append("- **Screen Recording**: preflight=\(rt.isScreenRecordingPreflightGranted) · appState=\(rt.isAppStateScreenRecordingGranted)")
        lines.append("- **Plist Bookmarks**: menuBarPlist=\(rt.hasMenuBarPlistAccess) · controlCenterPlist=\(rt.hasControlCenterPlistAccess)")
        lines.append("- **Hiding Engine**: configured=`\(rt.configuredHidingEngine)` · effective=`\(rt.effectiveHidingEngine)` · nativeActive=\(rt.separatorIsNativeHidingActive) · physicallyCollapsed=\(rt.separatorIsPhysicallyCollapsed)")
        lines.append("- **Display Mode**: `\(rt.displayMode)` · FloatingBar=\(rt.isFloatingBarVisible) · Focus=\(rt.focusSyncState.isFocusModeActive) (observed=\(rt.focusSyncState.lastObservedSystemFocusActive)) · Overflow=\(rt.isSystemOverflowDetected) (sawChevron=\(rt.lastScanSawOverflowIndicator), expanded=\(rt.lastOverflowIsExpanded))")
        lines.append("- **NotchFloorX**: \(String(format: "%.1f", rt.effectiveNotchFloorX)) · LeftBarrier=\(rt.leftBarrierX.map { String(format: "%.1f", $0) } ?? "-") · AutoOverflow=\(rt.automaticOverflowBundleIDs.joined(separator: ", "))")
        if let err = rt.assessmentEngine.lastErrorDescription, !err.isEmpty {
            lines.append("- **Assessment Error**: `\(err)`")
        }
        if let err = rt.controlCenterEngine.lastErrorDescription, !err.isEmpty {
            lines.append("- **ControlCenter Error**: `\(err)`")
        }
        if !rt.controlCenterEngine.unmatchedHiddenBundles.isEmpty {
            lines.append("- **ControlCenter Unmatched Hidden**: \(rt.controlCenterEngine.unmatchedHiddenBundles.joined(separator: ", "))")
        }
        lines.append("")
        lines.append("## Catalog Items (\(payload.catalogItems.count))")
        lines.append("| Display | BundleID | Section | PID | WinID | Bounds | Offscreen | Glyph |")
        lines.append("|---------|----------|---------|-----|-------|--------|-----------|-------|")
        for item in payload.catalogItems {
            let b = "\(Int(item.bounds.x)),\(Int(item.bounds.y)) \(Int(item.bounds.width))x\(Int(item.bounds.height))"
            let glyph = item.hasLiveSnapshot ? "\(Int(item.snapshotWidth ?? 0))x\(Int(item.snapshotHeight ?? 0))" : "no"
            lines.append("| \(item.displayName.replacingOccurrences(of: "|", with: "\\|")) | `\(item.bundleIdentifier)` | \(item.section) | \(item.pid) | \(item.windowID) | \(b) | \(item.isOffscreen ? "yes" : "no") | \(glyph) |")
        }
        lines.append("")
        let warnOrError = traceEvents.filter { $0.level == .warn || $0.level == .error }
        let highlighted = warnOrError.isEmpty ? Array(traceEvents.suffix(40)) : Array(warnOrError.suffix(40))
        lines.append("## Recent \(warnOrError.isEmpty ? "Trace Events" : "Warnings & Errors") (\(highlighted.count) / \(traceEvents.count) total)")
        if highlighted.isEmpty {
            lines.append("_No trace events recorded._")
        } else {
            lines.append("```text")
            for ev in highlighted {
                lines.append(ev.formattedLine())
            }
            lines.append("```")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: - Low-level Helpers

    private static func copyRedactedTextIfExists(from source: URL, to destination: URL) {
        guard FileManager.default.fileExists(atPath: source.path),
              let data = try? Data(contentsOf: source),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        let redacted = DiagnosticPrivacyRedactor.redactPaths(in: text)
        try? redacted.write(to: destination, atomically: true, encoding: .utf8)
    }

    private static func copyRedactedTopologyIfExists(
        from source: URL,
        to destination: URL,
        includeRawMenuTitles: Bool
    ) {
        guard FileManager.default.fileExists(atPath: source.path),
              let data = try? Data(contentsOf: source) else {
            return
        }
        if includeRawMenuTitles {
            copyRedactedTextIfExists(from: source, to: destination)
            return
        }
        guard let decoded = try? JSONDecoder().decode([String: [PersistedStatusItemTemplate]].self, from: data) else {
            return
        }
        var redacted: [String: [PersistedStatusItemTemplate]] = [:]
        for (bundleKey, templates) in decoded {
            redacted[DiagnosticPrivacyRedactor.redactPaths(in: bundleKey)] = templates.map { tpl in
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(
                        bundleIdentifier: tpl.key.bundleIdentifier,
                        itemTitle: DiagnosticPrivacyRedactor.redactMenuText(tpl.key.itemTitle, includeRaw: false),
                        axIdentifier: DiagnosticPrivacyRedactor.redactMenuText(tpl.key.axIdentifier, includeRaw: false)
                    ),
                    displayName: DiagnosticPrivacyRedactor.redactMenuText(tpl.displayName, includeRaw: false),
                    ownerName: tpl.ownerName,
                    bundleIdentifier: tpl.bundleIdentifier,
                    isMovable: tpl.isMovable
                )
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let outData = try? encoder.encode(redacted) {
            try? outData.write(to: destination, options: .atomic)
        }
    }

    private static func copyRedactedIconCacheIndexIfExists(
        from source: URL,
        to destination: URL,
        includeRawMenuTitles: Bool
    ) {
        guard FileManager.default.fileExists(atPath: source.path),
              let data = try? Data(contentsOf: source) else {
            return
        }
        if includeRawMenuTitles {
            copyRedactedTextIfExists(from: source, to: destination)
            return
        }
        guard let rawObj = try? JSONSerialization.jsonObject(with: data) else {
            return
        }
        func sanitizeJSON(_ obj: Any) -> Any {
            if let dict = obj as? [String: Any] {
                var out: [String: Any] = [:]
                for (k, v) in dict {
                    let newKey = k.contains("::")
                        ? DiagnosticPrivacyRedactor.redactCanonicalID(k, includeRaw: false)
                        : k
                    let lowerK = k.lowercased()
                    if let str = v as? String {
                        if lowerK == "canonicalid" || str.contains("::") {
                            out[newKey] = DiagnosticPrivacyRedactor.redactCanonicalID(str, includeRaw: false)
                        } else if lowerK == "displayname" || lowerK == "title" || lowerK == "axtitle" || lowerK == "axdescription" || lowerK == "itemtitle" {
                            out[newKey] = DiagnosticPrivacyRedactor.redactMenuText(str, includeRaw: false)
                        } else {
                            out[newKey] = DiagnosticPrivacyRedactor.redactPaths(in: str)
                        }
                    } else {
                        out[newKey] = sanitizeJSON(v)
                    }
                }
                return out
            }
            if let arr = obj as? [Any] {
                return arr.map(sanitizeJSON)
            }
            return obj
        }
        let sanitized = sanitizeJSON(rawObj)
        if let outData = try? JSONSerialization.data(withJSONObject: sanitized, options: [.prettyPrinted, .sortedKeys]) {
            try? outData.write(to: destination, options: .atomic)
        }
    }

    private static func copyAXString(_ element: AXUIElement, attr: String) -> String {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        guard err == .success, let str = value as? String else { return "" }
        return str
    }

    private static func copyAXBool(_ element: AXUIElement, attr: String) -> Bool? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        guard err == .success else { return nil }
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private static func copyAXFrame(_ element: AXUIElement) -> CodableRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pt)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz)
        return CodableRect(CGRect(origin: pt, size: sz))
    }

    private static func sysctlString(_ name: String) -> String {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "" }
        if let nullIdx = buf.firstIndex(of: 0) {
            return String(decoding: buf.prefix(nullIdx).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return String(decoding: buf.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func sysctlInt(_ name: String) -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return 0 }
        return Int(value)
    }

    private static func currentMemoryUsageMB() -> (physFootprintMB: Double?, residentMB: Double?) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (nil, nil) }
        let mb = 1024.0 * 1024.0
        return (Double(info.phys_footprint) / mb, Double(info.resident_size) / mb)
    }
}
