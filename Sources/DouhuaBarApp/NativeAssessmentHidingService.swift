import AppKit
import CoreGraphics
import DouhuaBarCore
import Foundation
@preconcurrency import ObjectiveC.runtime
import ScreenCaptureKit

/// macOS 27 native menu bar hiding backend powered by Apple's `MenuBarClientCore.framework`
/// (`MBAssessmentModeConfiguration` / `MBAssessmentModeAssertion`).
/// Uses an allowlist assertion so macOS conceals hidden items natively at the MenuBarAgent level
/// without stretching blank spacers or triggering the system `<<` overflow chevron.
@MainActor
final class NativeAssessmentHidingService {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
    private static let baselineSystemItems: [NSNumber] = (0...8).map { NSNumber(value: $0) }

    private static let loadedFrameworkHandle: UnsafeMutableRawPointer? = {
        dlopen(frameworkPath, RTLD_LAZY)
    }()

    static var isAvailable: Bool {
        _ = loadedFrameworkHandle
        return NSClassFromString("MBAssessmentModeConfiguration") != nil
            && NSClassFromString("MBAssessmentModeAssertion") != nil
    }

    private(set) var isAssertionActive: Bool = false
    private(set) var activeConcealedBundleIDs: Set<String> = []
    private(set) var lastErrorDescription: String?

    var clockFramesProvider: (() -> [CGRect])?
    var controlCenterFramesProvider: (() -> [CGRect])?
    var onBeforeEndGlobalSuspension: (() -> Void)?
    var onSystemFocusStateMayHaveChanged: (() -> Void)?
    var onNeedReconcile: (() -> Void)?
    var onStateChanged: (() -> Void)?

    private var activeAssertion: NSObject?
    private var activeAllowedBundles: Set<String>?
    private var pendingAssertion: NSObject?
    private var pendingAllowedBundles: Set<String>?
    private var activationGeneration: UInt64 = 0
    private var pendingTimeoutTask: Task<Void, Never>?
    private var lastFailedBundles: Set<String>?
    private var lastFailedAt: Date?
    private var lastPlan: NativeHidingPlan?

    private var temporaryRevealLeases: [UUID: String] = [:]
    private var globalSuspensionLeases: [UUID: String] = [:]
    private var peekOverrideAllowedBundles: Set<String>?
    private var peekOverrideConcealedBundles: Set<String>?
    private var activePeekAssertions: [UUID: NSObject] = [:]
    private var peekContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var peekTimeouts: [UUID: Task<Void, Never>] = [:]
    private var clockMouseMonitor: Any?
    private var clockRestoreTask: Task<Void, Never>?
    private var controlCenterWatchTask: Task<Void, Never>?
    private var sawClickInsideControlCenterPopover: Bool = false
    private var isWatchingControlCenterPopover: Bool = false
    private var activeVisibilityCovers: [UUID: (windows: [NSWindow], watchdog: Task<Void, Never>)] = [:]
    private var reusableVisibilityCoverPool: [CGDirectDisplayID: (window: NSWindow, imageView: NSImageView)] = [:]

    var activeTemporaryRevealBundles: Set<String> {
        Set(temporaryRevealLeases.values)
    }

    var activeAllowedBundleIDs: Set<String> {
        activeAllowedBundles ?? []
    }

    func waitForPendingActivation(timeoutMs: UInt64 = 500) async {
        let stepMs: UInt64 = 20
        let maxSteps = max(1, Int(timeoutMs / stepMs))
        for _ in 0..<maxSteps {
            if pendingAssertion == nil {
                return
            }
            try? await Task.sleep(for: .milliseconds(stepMs))
        }
    }

    static func isControlCenterFocusStatusVisible() -> Bool {
        let ccDomain = "com.apple.controlcenter" as CFString
        for key in ["NSStatusItem VisibleCC FocusModes", "NSStatusItem Visible FocusModes"] {
            if let raw = CFPreferencesCopyAppValue(key as CFString, ccDomain) {
                if let boolVal = raw as? Bool, boolVal {
                    return true
                }
                if let numVal = raw as? NSNumber, numVal.boolValue {
                    return true
                }
            }
        }
        if let raw = CFPreferencesCopyValue(
            "FocusModes" as CFString,
            ccDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        ) as? NSNumber, raw.intValue > 0 {
            return true
        }
        return false
    }

    func isBundleConcealed(_ bundleID: String) -> Bool {
        isAssertionActive && activeConcealedBundleIDs.contains(bundleID)
    }

    func reconcile(plan: NativeHidingPlan) {
        lastPlan = plan
        guard Self.isAvailable else {
            dropRestriction(clearFailureCache: true)
            return
        }
        guard globalSuspensionLeases.isEmpty, (plan.shouldRestrict || peekOverrideAllowedBundles != nil) else {
            dropRestriction(clearFailureCache: false)
            return
        }

        let revealSet = activeTemporaryRevealBundles
        let effectiveAllowed: Set<String>
        let effectiveConcealed: Set<String>
        if let overrideAllowed = peekOverrideAllowedBundles {
            effectiveAllowed = overrideAllowed
            effectiveConcealed = peekOverrideConcealedBundles ?? []
        } else {
            effectiveAllowed = Set(plan.allowedBundleIDs).union(revealSet)
            effectiveConcealed = plan.concealedBundleIDs.subtracting(revealSet)
        }

        if activeAssertion != nil, activeAllowedBundles == effectiveAllowed, pendingAssertion == nil {
            if activeConcealedBundleIDs != effectiveConcealed {
                activeConcealedBundleIDs = effectiveConcealed
                onStateChanged?()
            }
            return
        }

        if pendingAssertion != nil, pendingAllowedBundles == effectiveAllowed {
            return
        }

        if lastFailedBundles == effectiveAllowed,
           let lastFailedAt,
           Date().timeIntervalSince(lastFailedAt) < 2.0 {
            return
        }

        guard let configuration = Self.makeConfiguration(allowedBundleIdentifiers: effectiveAllowed.sorted()),
              let newAssertion = Self.makeAssertion() else {
            lastErrorDescription = "MBAssessmentMode classes unavailable"
            onStateChanged?()
            return
        }

        cancelPendingActivation()
        activationGeneration &+= 1
        let generation = activationGeneration
        let expectedAssertionID = ObjectIdentifier(newAssertion)
        pendingAssertion = newAssertion
        pendingAllowedBundles = effectiveAllowed

        pendingTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled, let self, self.activationGeneration == generation else { return }
            if let timedOut = self.pendingAssertion {
                Self.invalidateAssertion(timedOut)
            }
            self.pendingAssertion = nil
            self.pendingAllowedBundles = nil
            self.lastFailedBundles = effectiveAllowed
            self.lastFailedAt = Date()
            self.lastErrorDescription = "Activation timeout (2.0s)"
            self.onStateChanged?()
        }

        Self.activateAssertion(newAssertion, configuration: configuration) { [weak self] errorMessage in
            Task { @MainActor [weak self] in
                guard let self, self.activationGeneration == generation else { return }
                self.pendingTimeoutTask?.cancel()
                self.pendingTimeoutTask = nil

                guard let activated = self.pendingAssertion,
                      ObjectIdentifier(activated) == expectedAssertionID else { return }
                self.pendingAssertion = nil
                self.pendingAllowedBundles = nil

                if let errorMessage {
                    Self.invalidateAssertion(activated)
                    self.lastFailedBundles = effectiveAllowed
                    self.lastFailedAt = Date()
                    self.lastErrorDescription = errorMessage
                    DiagnosticRecorder.shared.record(
                        .hiding,
                        level: .error,
                        "Assessment assertion activation failed",
                        metadata: [
                            "error": errorMessage,
                            "allowedCount": "\(effectiveAllowed.count)",
                            "concealedCount": "\(effectiveConcealed.count)"
                        ]
                    )
                    self.onStateChanged?()
                    return
                }

                // Double-buffered swap: invalidate the previous assertion ONLY after the new one succeeded.
                let previousAssertion = self.activeAssertion
                self.activeAssertion = activated
                self.activeAllowedBundles = effectiveAllowed
                self.activeConcealedBundleIDs = effectiveConcealed
                self.isAssertionActive = true
                self.lastFailedBundles = nil
                self.lastFailedAt = nil
                self.lastErrorDescription = nil
                DiagnosticRecorder.shared.record(
                    .hiding,
                    "Assessment assertion active",
                    metadata: [
                        "allowedCount": "\(effectiveAllowed.count)",
                        "concealedCount": "\(effectiveConcealed.count)",
                        "concealed": effectiveConcealed.sorted().joined(separator: ",")
                    ]
                )
                self.installClockMouseMonitorIfNeeded()
                self.onStateChanged?()

                if let previousAssertion, previousAssertion !== activated {
                    Self.invalidateAssertion(previousAssertion)
                }
            }
        }
    }

    @discardableResult
    func beginTemporaryReveal(bundleID: String, triggerImmediateReconcile: Bool = true) -> UUID {
        let leaseID = UUID()
        temporaryRevealLeases[leaseID] = bundleID
        if triggerImmediateReconcile {
            triggerReconcile()
        }
        return leaseID
    }

    func endTemporaryReveal(_ leaseID: UUID, triggerImmediateReconcile: Bool = true) {
        guard temporaryRevealLeases.removeValue(forKey: leaseID) != nil else { return }
        if triggerImmediateReconcile {
            triggerReconcile()
        }
    }

    @discardableResult
    func beginGlobalSuspension(reason: String) -> UUID {
        let leaseID = UUID()
        let wasEmpty = globalSuspensionLeases.isEmpty
        globalSuspensionLeases[leaseID] = reason
        if wasEmpty {
            dropRestriction(clearFailureCache: false)
        }
        return leaseID
    }

    func endGlobalSuspension(_ leaseID: UUID, triggerImmediateReconcile: Bool = true) {
        guard globalSuspensionLeases.removeValue(forKey: leaseID) != nil else { return }
        if globalSuspensionLeases.isEmpty && triggerImmediateReconcile {
            triggerReconcile()
        }
    }

    /// Sets a double-buffered peek allowlist override so glyph capture transitions cleanly between slices
    /// without dropping the active `MBAssessmentModeAssertion` into a 16-item `<<` overflow burst.
    func setPeekOverride(allowedBundleIDs: Set<String>, concealedBundleIDs: Set<String>) {
        peekOverrideAllowedBundles = allowedBundleIDs
        peekOverrideConcealedBundles = concealedBundleIDs
        triggerReconcile()
    }

    func clearPeekOverride(triggerImmediateReconcile: Bool = true) {
        let hadOverride = (peekOverrideAllowedBundles != nil || peekOverrideConcealedBundles != nil)
        peekOverrideAllowedBundles = nil
        peekOverrideConcealedBundles = nil
        if hadOverride && triggerImmediateReconcile {
            triggerReconcile()
        }
    }

    /// Temporarily activates an allowlist assertion that conceals `concealingBundleIDs` while keeping
    /// `allowed` (including ownBundleID, protected system bundles, and any overflowed/newly-launched apps)
    /// visible so macOS 27 `MenuBarAgent` unfolds `<<` and materializes all trapped status items.
    /// Returns a release closure that synchronously invalidates the temporary assertion.
    func activateTemporaryPeek(
        concealingBundleIDs: Set<String>,
        runningBundleIDs: Set<String>,
        ownBundleID: String?,
        ensuringAllowedBundleIDs: Set<String> = []
    ) async -> (@MainActor () -> Void)? {
        guard Self.isAvailable, !concealingBundleIDs.isEmpty else {
            return nil
        }

        var allowed = runningBundleIDs
            .union(NativeHidingPlanner.protectedBundleIDs)
            .union(ensuringAllowedBundleIDs.filter { !$0.isEmpty })
        if let ownBundleID, !ownBundleID.isEmpty {
            allowed.insert(ownBundleID)
        }
        allowed.subtract(concealingBundleIDs)

        guard let configuration = Self.makeConfiguration(allowedBundleIdentifiers: allowed.sorted()),
              let peekAssertion = Self.makeAssertion() else {
            return nil
        }

        let peekID = UUID()
        activePeekAssertions[peekID] = peekAssertion

        let activated = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            peekContinuations[peekID] = continuation
            peekTimeouts[peekID] = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                self.peekTimeouts.removeValue(forKey: peekID)
                if let cont = self.peekContinuations.removeValue(forKey: peekID) {
                    if let timedOut = self.activePeekAssertions.removeValue(forKey: peekID) {
                        Self.invalidateAssertion(timedOut)
                    }
                    DiagnosticRecorder.shared.record(
                        .hiding,
                        level: .warn,
                        "Temporary peek assertion timed out",
                        metadata: ["concealingCount": "\(concealingBundleIDs.count)"]
                    )
                    cont.resume(returning: false)
                }
            }

            Self.activateAssertion(peekAssertion, configuration: configuration) { [weak self] errorMessage in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.peekTimeouts.removeValue(forKey: peekID)?.cancel()
                    guard let cont = self.peekContinuations.removeValue(forKey: peekID) else {
                        if let orphaned = self.activePeekAssertions.removeValue(forKey: peekID) {
                            Self.invalidateAssertion(orphaned)
                        }
                        return
                    }
                    if errorMessage != nil {
                        if let failed = self.activePeekAssertions.removeValue(forKey: peekID) {
                            Self.invalidateAssertion(failed)
                        }
                        cont.resume(returning: false)
                    } else {
                        cont.resume(returning: true)
                    }
                }
            }
        }

        guard activated, activePeekAssertions[peekID] != nil else {
            DiagnosticRecorder.shared.record(
                .hiding,
                level: .warn,
                "Temporary peek assertion failed",
                metadata: ["concealingCount": "\(concealingBundleIDs.count)"]
            )
            invalidatePeek(id: peekID)
            return nil
        }

        DiagnosticRecorder.shared.record(
            .hiding,
            "Temporary peek assertion active",
            metadata: [
                "concealingCount": "\(concealingBundleIDs.count)",
                "ensuringAllowed": ensuringAllowedBundleIDs.sorted().joined(separator: ",")
            ]
        )
        return { @MainActor [weak self] in
            self?.invalidatePeek(id: peekID)
        }
    }

    private func invalidatePeek(id: UUID) {
        peekTimeouts.removeValue(forKey: id)?.cancel()
        if let cont = peekContinuations.removeValue(forKey: id) {
            cont.resume(returning: false)
        }
        if let assertion = activePeekAssertions.removeValue(forKey: id) {
            Self.invalidateAssertion(assertion)
        }
    }

    func deactivateAll() {
        clockRestoreTask?.cancel()
        clockRestoreTask = nil
        for id in Array(activePeekAssertions.keys) {
            invalidatePeek(id: id)
        }
        peekOverrideAllowedBundles = nil
        peekOverrideConcealedBundles = nil
        temporaryRevealLeases.removeAll()
        globalSuspensionLeases.removeAll()
        controlCenterWatchTask?.cancel()
        controlCenterWatchTask = nil
        isWatchingControlCenterPopover = false
        sawClickInsideControlCenterPopover = false
        removeAllVisibilityCovers()
        lastPlan = nil
        dropRestriction(clearFailureCache: true)
    }

    private func triggerReconcile() {
        if let onNeedReconcile {
            onNeedReconcile()
        } else if let lastPlan {
            reconcile(plan: lastPlan)
        }
    }

    private func cancelPendingActivation() {
        pendingTimeoutTask?.cancel()
        pendingTimeoutTask = nil
        if let pending = pendingAssertion {
            Self.invalidateAssertion(pending)
        }
        pendingAssertion = nil
        pendingAllowedBundles = nil
    }

    private func dropRestriction(clearFailureCache: Bool) {
        let hadState = isAssertionActive
            || activeAssertion != nil
            || pendingAssertion != nil
            || !activeConcealedBundleIDs.isEmpty

        activationGeneration &+= 1
        cancelPendingActivation()

        if let active = activeAssertion {
            Self.invalidateAssertion(active)
        }
        activeAssertion = nil
        activeAllowedBundles = nil
        activeConcealedBundleIDs = []
        isAssertionActive = false
        controlCenterWatchTask?.cancel()
        controlCenterWatchTask = nil
        isWatchingControlCenterPopover = false
        sawClickInsideControlCenterPopover = false
        removeClockMouseMonitor()

        if clearFailureCache {
            lastFailedBundles = nil
            lastFailedAt = nil
            lastErrorDescription = nil
        }
        if hadState {
            DiagnosticRecorder.shared.record(
                .hiding,
                "Assessment restriction dropped",
                metadata: ["clearFailureCache": "\(clearFailureCache)"]
            )
            onStateChanged?()
        }
    }

    struct AssessmentEngineDiagnosticSnapshot: Codable, Sendable {
        let isAvailable: Bool
        let isAssertionActive: Bool
        let hasPendingAssertion: Bool
        let activeAllowedBundles: [String]
        let activeConcealedBundles: [String]
        let activeTemporaryRevealBundles: [String]
        let globalSuspensionReasons: [String]
        let hasPeekOverride: Bool
        let lastErrorDescription: String?
    }

    func diagnosticSnapshot() -> AssessmentEngineDiagnosticSnapshot {
        AssessmentEngineDiagnosticSnapshot(
            isAvailable: Self.isAvailable,
            isAssertionActive: isAssertionActive,
            hasPendingAssertion: pendingAssertion != nil,
            activeAllowedBundles: (activeAllowedBundles ?? []).sorted(),
            activeConcealedBundles: activeConcealedBundleIDs.sorted(),
            activeTemporaryRevealBundles: activeTemporaryRevealBundles.sorted(),
            globalSuspensionReasons: globalSuspensionLeases.values.sorted(),
            hasPeekOverride: peekOverrideAllowedBundles != nil || peekOverrideConcealedBundles != nil,
            lastErrorDescription: lastErrorDescription
        )
    }

    // MARK: - Clock / Notification Center Activation Bridge

    private func installClockMouseMonitorIfNeeded() {
        guard clockMouseMonitor == nil else { return }
        clockMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            if SyntheticEventTag.isDouhuaSynthetic(event) { return }
            let location = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                self?.handleGlobalLeftMouseDownForClockBridge(mouseLoc: location)
            }
        }
    }

    private func removeClockMouseMonitor() {
        if let monitor = clockMouseMonitor {
            NSEvent.removeMonitor(monitor)
            clockMouseMonitor = nil
        }
    }

    private func handleGlobalLeftMouseDownForClockBridge(mouseLoc: NSPoint = NSEvent.mouseLocation) {
        guard isAssertionActive else {
            return
        }

        let primaryScreen = NSScreen.screens.first ?? NSScreen.main
        let primaryHeight = primaryScreen?.frame.height ?? 0
        guard primaryHeight > 0 else { return }
        let menuBarHeight = max(28.0, primaryScreen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 38.0)

        let clickedScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.screens.first
        let clickedTopY = clickedScreen?.frame.maxY ?? primaryHeight

        if isWatchingControlCenterPopover,
           Self.isPointInsideControlCenterPopoverWindow(appKitPoint: mouseLoc, primaryScreenHeight: primaryHeight)
            || mouseLoc.y < clickedTopY - menuBarHeight {
            sawClickInsideControlCenterPopover = true
        }

        let clockFrames = clockFramesProvider?() ?? []
        for cgClockFrame in clockFrames where cgClockFrame.width > 4 && cgClockFrame.height > 4 {
            let appKitClockRect = ScreenCoordinateSpace.quartzToAppKit(
                cgClockFrame,
                primaryScreenHeight: primaryHeight
            ).insetBy(dx: -4, dy: -4)

            if appKitClockRect.contains(mouseLoc) {
                // Zero-flash Notification Center activation (Bartender 7 GoldenGateClockActivationBridge pattern):
                // post the system Notification Center symbolic hotkey directly WITHOUT dropping MBAssessmentModeAssertion
                // for 1.5s, so hidden third-party icons never flash onscreen.
                clockRestoreTask?.cancel()
                clockRestoreTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(35))
                    guard !Task.isCancelled else { return }
                    Self.postNotificationCenterShortcut()
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, let self else { return }
                    self.onBeforeEndGlobalSuspension?()
                }
                return
            }
        }

        let ccFrames = controlCenterFramesProvider?() ?? []
        for cgCCFrame in ccFrames where cgCCFrame.width > 4 && cgCCFrame.height > 4 {
            let baseCCRect = ScreenCoordinateSpace.quartzToAppKit(
                cgCCFrame,
                primaryScreenHeight: primaryHeight
            )
            let appKitCCRect = baseCCRect.insetBy(dx: -6, dy: -4)

            if appKitCCRect.contains(mouseLoc) {
                watchControlCenterPopoverForFocusChange()
                return
            }
        }
    }

    private func watchControlCenterPopoverForFocusChange() {
        controlCenterWatchTask?.cancel()
        isWatchingControlCenterPopover = true
        sawClickInsideControlCenterPopover = false
        controlCenterWatchTask = Task { @MainActor [weak self] in
            defer {
                self?.isWatchingControlCenterPopover = false
            }
            var sawPopoverOpen = false
            for _ in 0..<72 {
                guard !Task.isCancelled, let self else { return }
                let visible = Self.isControlCenterPopoverWindowVisible()
                if visible {
                    sawPopoverOpen = true
                } else if sawPopoverOpen {
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                    if self.sawClickInsideControlCenterPopover {
                        self.onSystemFocusStateMayHaveChanged?()
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private nonisolated static func controlCenterPopoverWindowFrames() -> [CGRect] {
        let ccPIDs = RunningAppCache.pids(forBundleIDs: [
            "com.apple.controlcenter",
            "com.apple.MenuBarAgent",
            "com.apple.Focus"
        ])
        guard !ccPIDs.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var frames: [CGRect] = []
        for win in list {
            guard let pid = win[kCGWindowOwnerPID as String] as? Int32,
                  ccPIDs.contains(pid),
                  let dict = win[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  bounds.width >= 120,
                  bounds.height >= 90 else {
                continue
            }
            frames.append(bounds)
        }
        return frames
    }

    // MARK: - Zero-Flash Visibility Cover (Bartender 7 GoldenGateAssessmentVisibilityCoverWindow)

    func beginVisibilityCover(maxDurationSeconds: Double = 1.6) async -> UUID? {
        guard CGPreflightScreenCaptureAccess(),
              !NSScreen.screens.isEmpty else {
            return nil
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            let excludedOwn = shareable.windows.filter { $0.owningApplication?.processID == ownPID }
            struct ScreenCoverSpec: @unchecked Sendable {
                let index: Int
                let displayID: CGDirectDisplayID
                let rect: NSRect
                let stripW: CGFloat
                let stripH: CGFloat
                let filter: SCContentFilter
                let config: SCStreamConfiguration
            }

            var specs: [ScreenCoverSpec] = []
            for (idx, screen) in NSScreen.screens.enumerated() {
                let stripH = screen.auxiliaryTopRightArea?.height
                    ?? max(28.0, NSStatusBar.system.thickness + 4.0)
                let stripW = screen.frame.width
                guard stripW > 100, stripH > 16 else { continue }

                let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                let displayID = screenNumber.map { CGDirectDisplayID($0.uint32Value) } ?? CGMainDisplayID()
                let scale = screen.backingScaleFactor

                guard let display = shareable.displays.first(where: { $0.displayID == displayID })
                    ?? shareable.displays.first(where: { $0.frame.intersects(screen.frame) }) else {
                    continue
                }

                let filter = SCContentFilter(display: display, excludingWindows: excludedOwn)
                let config = SCStreamConfiguration()
                config.sourceRect = CGRect(x: 0, y: 0, width: stripW, height: stripH)
                config.width = max(64, Int(stripW * scale))
                config.height = max(16, Int(stripH * scale))
                config.showsCursor = false
                config.capturesAudio = false

                let rect = NSRect(
                    x: screen.frame.minX,
                    y: screen.frame.maxY - stripH,
                    width: stripW,
                    height: stripH
                )
                specs.append(ScreenCoverSpec(index: idx, displayID: displayID, rect: rect, stripW: stripW, stripH: stripH, filter: filter, config: config))
            }

            let captured: [(index: Int, displayID: CGDirectDisplayID, rect: NSRect, stripW: CGFloat, stripH: CGFloat, cgImage: CGImage)] = await withTaskGroup(
                of: (Int, CGDirectDisplayID, NSRect, CGFloat, CGFloat, CGImage?).self
            ) { group in
                for spec in specs {
                    group.addTask {
                        let image = try? await SCScreenshotManager.captureImage(
                            contentFilter: spec.filter,
                            configuration: spec.config
                        )
                        return (spec.index, spec.displayID, spec.rect, spec.stripW, spec.stripH, image)
                    }
                }
                var out: [(Int, CGDirectDisplayID, NSRect, CGFloat, CGFloat, CGImage)] = []
                for await item in group {
                    if let img = item.5 {
                        out.append((item.0, item.1, item.2, item.3, item.4, img))
                    }
                }
                return out.sorted { $0.0 < $1.0 }
            }

            var createdWindows: [NSWindow] = []
            for item in captured {
                let nsImage = NSImage(cgImage: item.cgImage, size: NSSize(width: item.stripW, height: item.stripH))
                let pooledEntry: (window: NSWindow, imageView: NSImageView)
                if let existing = reusableVisibilityCoverPool[item.displayID] {
                    pooledEntry = existing
                } else {
                    let coverWindow = NSWindow(
                        contentRect: item.rect,
                        styleMask: [.borderless],
                        backing: .buffered,
                        defer: false
                    )
                    coverWindow.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
                    coverWindow.isOpaque = false
                    coverWindow.backgroundColor = .clear
                    coverWindow.hasShadow = false
                    coverWindow.ignoresMouseEvents = true
                    coverWindow.sharingType = .none
                    coverWindow.tabbingMode = .disallowed
                    coverWindow.isRestorable = false
                    coverWindow.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
                    coverWindow.setAccessibilityElement(false)
                    coverWindow.setAccessibilityHidden(true)

                    let imageView = NSImageView(frame: NSRect(origin: .zero, size: item.rect.size))
                    imageView.imageScaling = .scaleAxesIndependently
                    coverWindow.contentView = imageView
                    _ = WindowServerBridge.applyStickyWindowTag(windowNumber: coverWindow.windowNumber)
                    pooledEntry = (coverWindow, imageView)
                    reusableVisibilityCoverPool[item.displayID] = pooledEntry
                }
                if pooledEntry.window.frame != item.rect {
                    pooledEntry.window.setFrame(item.rect, display: false)
                }
                pooledEntry.imageView.frame = NSRect(origin: .zero, size: item.rect.size)
                pooledEntry.imageView.image = nsImage
                pooledEntry.window.orderFrontRegardless()
                createdWindows.append(pooledEntry.window)
            }

            guard !createdWindows.isEmpty else { return nil }
            let token = UUID()
            let watchdog = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int64(max(0.3, maxDurationSeconds) * 1000.0)))
                self?.endVisibilityCover(token)
            }
            activeVisibilityCovers[token] = (createdWindows, watchdog)
            // ProMotion-aware two-frame sync wait (~17ms on 120Hz displays, ~34ms on 60Hz displays)
            let maxFPS = max(30, NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60)
            let syncWaitMs = max(12, Int(ceil(2000.0 / Double(maxFPS))))
            try? await Task.sleep(for: .milliseconds(syncWaitMs))
            return token
        } catch {
            return nil
        }
    }

    func endVisibilityCover(_ token: UUID?) {
        guard let token, let entry = activeVisibilityCovers.removeValue(forKey: token) else {
            return
        }
        entry.watchdog.cancel()
        for window in entry.windows {
            window.orderOut(nil)
        }
    }

    private func removeAllVisibilityCovers() {
        for (_, entry) in activeVisibilityCovers {
            entry.watchdog.cancel()
            for window in entry.windows {
                window.orderOut(nil)
            }
        }
        activeVisibilityCovers.removeAll()
    }

    private nonisolated static func isControlCenterPopoverWindowVisible() -> Bool {
        !controlCenterPopoverWindowFrames().isEmpty
    }

    private nonisolated static func isPointInsideControlCenterPopoverWindow(
        appKitPoint: NSPoint,
        primaryScreenHeight: CGFloat
    ) -> Bool {
        let quartzPoint = CGPoint(x: appKitPoint.x, y: primaryScreenHeight - appKitPoint.y)
        return controlCenterPopoverWindowFrames().contains { $0.contains(quartzPoint) }
    }

    private static func postNotificationCenterShortcut() {
        guard let (keyCode, flags) = configuredNotificationCenterShortcut() else {
            return
        }
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func configuredNotificationCenterShortcut() -> (CGKeyCode, CGEventFlags)? {
        if let hotkeys = CFPreferencesCopyValue(
            "AppleSymbolicHotKeys" as CFString,
            "com.apple.symbolichotkeys" as CFString,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String: Any],
           let ncEntry = hotkeys["163"] as? [String: Any] {
            guard (ncEntry["enabled"] as? Bool) == true else {
                return nil
            }
            if let value = ncEntry["value"] as? [String: Any],
               let params = value["parameters"] as? [NSNumber],
               params.count >= 3 {
                let keyCode = CGKeyCode(truncating: params[1])
                let rawModifiers = UInt64(truncating: params[2])
                let flags = CGEventFlags(rawValue: rawModifiers)
                if keyCode < 256 {
                    return (keyCode, flags)
                }
            }
        }
        // macOS default Notification Center shortcut: Fn+N (`0x2d` + `.maskSecondaryFn`).
        return (CGKeyCode(0x2d), .maskSecondaryFn)
    }

    // MARK: - MenuBarClientCore ObjC Runtime Bridge

    private static func makeConfiguration(allowedBundleIdentifiers: [String]) -> NSObject? {
        guard let cls: AnyClass = NSClassFromString("MBAssessmentModeConfiguration") else {
            return nil
        }
        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        guard let allocUnmanaged = (cls as? NSObject.Type)?.perform(allocSel) else {
            return nil
        }
        let allocPtr = allocUnmanaged.toOpaque()
        guard let initMethod = class_getInstanceMethod(cls, initSel) else {
            Unmanaged<AnyObject>.fromOpaque(allocPtr).release()
            return nil
        }
        let imp = method_getImplementation(initMethod)
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, NSArray, NSArray) -> Unmanaged<AnyObject>?
        let initFn = unsafeBitCast(imp, to: InitFn.self)
        guard let initialized = initFn(
            allocPtr,
            initSel,
            baselineSystemItems as NSArray,
            allowedBundleIdentifiers as NSArray
        ) else {
            return nil
        }
        return initialized.takeRetainedValue() as? NSObject
    }

    private static func makeAssertion() -> NSObject? {
        guard let cls = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type else {
            return nil
        }
        return cls.init()
    }

    private static func activateAssertion(
        _ assertion: NSObject,
        configuration: NSObject,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        let sel = NSSelectorFromString("activateWithConfiguration:completionHandler:")
        guard assertion.responds(to: sel),
              let method = class_getInstanceMethod(type(of: assertion), sel) else {
            completion("MBAssessmentModeAssertion does not respond to activateWithConfiguration:completionHandler:")
            return
        }
        let imp = method_getImplementation(method)
        typealias ActivateFn = @convention(c) (
            NSObject,
            Selector,
            NSObject,
            @escaping @convention(block) (NSError?) -> Void
        ) -> Void
        let activateFn = unsafeBitCast(imp, to: ActivateFn.self)
        activateFn(assertion, sel, configuration) { error in
            completion(error?.localizedDescription)
        }
    }

    private static func invalidateAssertion(_ assertion: NSObject) {
        let sel = NSSelectorFromString("invalidate")
        if assertion.responds(to: sel) {
            _ = assertion.perform(sel)
        }
    }
}
