import AppKit
import CoreAudio
import CoreGraphics
import CoreLocation
import IOKit.ps
import DouhuaBarCore

@MainActor
private final class WiFiLocationAuthorizationHelper: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onAuthorizationChanged: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    func requestAuthorization(openSettingsIfDenied: Bool) {
        let status = manager.authorizationStatus
        if status == .notDetermined {
            NSApp.activate(ignoringOtherApps: true)
            manager.requestWhenInUseAuthorization()
        } else if (status == .denied || status == .restricted) && openSettingsIfDenied {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.onAuthorizationChanged?()
        }
    }
}

/// Observes system context changes (battery, appearance, displays, mic, screen sharing, frontmost app, sleep/wake)
/// with 2-phase hardware topology debounce (300ms + 1200ms) and hover/scroll triggers.
@MainActor
final class SystemMonitorService {
    var onContextChanged: ((SystemContextSnapshot) -> Void)?
    var onMenuBarHoverTriggered: ((NSPoint) -> Void)?
    var onMenuBarScrollTriggered: ((_ deltaY: CGFloat, _ location: NSPoint) -> Void)?
    var onMenuBarOptionRightClick: ((NSPoint) -> Void)?
    var onMenuBarLeftClick: ((_ location: NSPoint, _ clickCount: Int) -> Void)?
    var onSessionActivityChanged: ((_ isInactive: Bool) -> Void)?
    var onWakeOrSpaceChanged: (() -> Void)?
    var onMenuBarOwningAppLayoutSettled: (() -> Void)?
    var onApplicationWillLaunch: ((NSRunningApplication) -> Void)?
    var onApplicationLaunched: ((NSRunningApplication) -> Void)?
    var onApplicationTerminated: ((_ pid: Int32, _ bundleID: String?) -> Void)?
    var onMenuBarWindowListChanged: (() -> Void)?
    var onWiFiLocationAuthorizationChanged: (() -> Void)?
    var mainToggleFrameProvider: (() -> CGRect?)?

    private var wifiLocationHelper: WiFiLocationAuthorizationHelper?
    private static var sharedStatusProbeManager: CLLocationManager?

    static func currentWiFiLocationAuthorizationStatus() -> CLAuthorizationStatus {
        let manager: CLLocationManager
        if let existing = sharedStatusProbeManager {
            manager = existing
        } else {
            let created = CLLocationManager()
            sharedStatusProbeManager = created
            manager = created
        }
        return manager.authorizationStatus
    }

    func wifiLocationAuthorizationStatus() -> CLAuthorizationStatus {
        wifiLocationHelper?.authorizationStatus ?? Self.currentWiFiLocationAuthorizationStatus()
    }

    static var isWiFiLocationAuthorized: Bool {
        let status = currentWiFiLocationAuthorizationStatus()
        return status == .authorizedAlways || status == .authorized
    }

    @discardableResult
    private func ensureWiFiLocationHelper() -> WiFiLocationAuthorizationHelper {
        if let existing = wifiLocationHelper {
            return existing
        }
        let helper = WiFiLocationAuthorizationHelper()
        helper.onAuthorizationChanged = { [weak self] in
            guard let self else { return }
            self.refreshAndNotifyContext()
            self.onWiFiLocationAuthorizationChanged?()
        }
        wifiLocationHelper = helper
        return helper
    }

    func requestWiFiLocationPermission(openSettingsIfDenied: Bool = true) {
        let helper = ensureWiFiLocationHelper()
        helper.requestAuthorization(openSettingsIfDenied: openSettingsIfDenied)
    }

    private(set) var currentContext: SystemContextSnapshot = SystemContextSnapshot()

    private var hoverEnabled: Bool = false
    private var hoverDelayMs: Int = 350
    private var scrollEnabled: Bool = true
    private var quickHideGesture: MenuBarQuickHideModifier = .optionRightClick
    private var emptyMenuBarClickMode: EmptyMenuBarClickMode = .disabled
    private var needsBatteryCheck: Bool = false
    private var needsMicCheck: Bool = false
    private var needsScreenSharingCheck: Bool = false
    private var needsWiFiSSIDCheck: Bool = false
    private var needsTimeScheduleCheck: Bool = false
    private var hideMainStatusIcon: Bool = false
    private var installedQuickHideGesture: MenuBarQuickHideModifier?
    private(set) var isScreenLocked: Bool = false
    private(set) var areScreensAsleep: Bool = false
    private(set) var isSystemAsleep: Bool = false
    var isSessionInactive: Bool { isScreenLocked || areScreensAsleep || isSystemAsleep }

    private var needsContextPolling: Bool {
        needsBatteryCheck || needsMicCheck || needsScreenSharingCheck || needsWiFiSSIDCheck || needsTimeScheduleCheck
    }

    var isOnBatteryOrLowPower: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return true
        }
        return detectBatteryPowerAndPercent().onBattery
    }

    private var globalMouseMonitor: Any?
    private var globalScrollMonitor: Any?
    private var globalOptionRightClickMonitor: Any?
    private var globalEmptyBarLeftClickMonitor: Any?
    private var themeFollowUpTask: Task<Void, Never>?
    private var hoverWorkItem: DispatchWorkItem?
    private var topologyDebounceTask: Task<Void, Never>?
    private var lastHoverTriggerTime: Date = .distantPast
    private var lastDismissCooldownTime: Date = .distantPast
    private var lastScrollTriggerTime: Date = .distantPast
    private var pollingTimer: Timer?
    private var windowWatchTimer: Timer?
    private var runningAppsObservation: NSKeyValueObservation?
    private var knownRunningPIDs: Set<Int32> = []
    private var notifiedLaunchPIDs: Set<Int32> = []
    private var lastMenuBarWindowSignature: [UInt32] = []
    private var observers: [NSObjectProtocol] = []

    private let conferencingBundleIDs: Set<String> = [
        "us.zoom.xos",
        "com.microsoft.teams",
        "com.microsoft.teams2",
        "com.tencent.meeting",
        "com.electron.lark",
        "com.bytedance.feishu",
        "com.obsproject.obs-studio",
        "com.cisco.webexmeetingsapp"
    ]

    func start(
        hoverEnabled: Bool,
        hoverDelayMs: Int,
        scrollEnabled: Bool,
        quickHideGesture: MenuBarQuickHideModifier = .optionRightClick,
        emptyMenuBarClickMode: EmptyMenuBarClickMode = .disabled,
        needsBatteryCheck: Bool = false,
        needsMicCheck: Bool = false,
        needsScreenSharingCheck: Bool = false,
        needsWiFiSSIDCheck: Bool = false,
        needsTimeScheduleCheck: Bool = false,
        hideMainStatusIcon: Bool = false
    ) {
        self.hoverEnabled = hoverEnabled
        self.hoverDelayMs = hoverDelayMs
        self.scrollEnabled = scrollEnabled
        self.quickHideGesture = quickHideGesture
        self.emptyMenuBarClickMode = emptyMenuBarClickMode
        self.needsBatteryCheck = needsBatteryCheck
        self.needsMicCheck = needsMicCheck
        self.needsScreenSharingCheck = needsScreenSharingCheck
        self.needsWiFiSSIDCheck = needsWiFiSSIDCheck
        self.needsTimeScheduleCheck = needsTimeScheduleCheck
        self.hideMainStatusIcon = hideMainStatusIcon

        if needsWiFiSSIDCheck {
            let helper = ensureWiFiLocationHelper()
            if helper.authorizationStatus == .notDetermined && NSApp.isActive {
                helper.requestAuthorization(openSettingsIfDenied: false)
            }
        }
        currentContext = captureCurrentContext()
        setupSystemNotifications()
        reconcileEventMonitors()
        reconcilePollingTimer()
    }

    func updateInteractionSettings(
        hoverEnabled: Bool,
        hoverDelayMs: Int,
        scrollEnabled: Bool,
        quickHideGesture: MenuBarQuickHideModifier = .optionRightClick,
        emptyMenuBarClickMode: EmptyMenuBarClickMode = .disabled,
        needsBatteryCheck: Bool = false,
        needsMicCheck: Bool = false,
        needsScreenSharingCheck: Bool = false,
        needsWiFiSSIDCheck: Bool = false,
        needsTimeScheduleCheck: Bool = false,
        hideMainStatusIcon: Bool = false
    ) {
        self.hoverEnabled = hoverEnabled
        self.hoverDelayMs = hoverDelayMs
        self.scrollEnabled = scrollEnabled
        self.quickHideGesture = quickHideGesture
        self.emptyMenuBarClickMode = emptyMenuBarClickMode
        self.needsBatteryCheck = needsBatteryCheck
        self.needsMicCheck = needsMicCheck
        self.needsScreenSharingCheck = needsScreenSharingCheck
        let hadWiFiCheck = self.needsWiFiSSIDCheck
        self.needsWiFiSSIDCheck = needsWiFiSSIDCheck
        self.needsTimeScheduleCheck = needsTimeScheduleCheck
        self.hideMainStatusIcon = hideMainStatusIcon
        if needsWiFiSSIDCheck && !hadWiFiCheck {
            let helper = ensureWiFiLocationHelper()
            if helper.authorizationStatus == .notDetermined && NSApp.isActive {
                helper.requestAuthorization(openSettingsIfDenied: false)
            }
        }
        reconcileEventMonitors()
        reconcilePollingTimer()
    }

    func stop() {
        hoverWorkItem?.cancel()
        hoverWorkItem = nil
        topologyDebounceTask?.cancel()
        topologyDebounceTask = nil
        themeFollowUpTask?.cancel()
        themeFollowUpTask = nil
        pollingTimer?.invalidate()
        pollingTimer = nil
        windowWatchTimer?.invalidate()
        windowWatchTimer = nil
        runningAppsObservation?.invalidate()
        runningAppsObservation = nil
        knownRunningPIDs.removeAll()
        notifiedLaunchPIDs.removeAll()
        lastMenuBarWindowSignature.removeAll()
        if let m = globalMouseMonitor {
            NSEvent.removeMonitor(m)
            globalMouseMonitor = nil
        }
        if let s = globalScrollMonitor {
            NSEvent.removeMonitor(s)
            globalScrollMonitor = nil
        }
        if let r = globalOptionRightClickMonitor {
            NSEvent.removeMonitor(r)
            globalOptionRightClickMonitor = nil
        }
        if let l = globalEmptyBarLeftClickMonitor {
            NSEvent.removeMonitor(l)
            globalEmptyBarLeftClickMonitor = nil
        }
        installedQuickHideGesture = nil
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        observers.removeAll()
    }

    func captureCurrentContext() -> SystemContextSnapshot {
        let powerInfo: (onBattery: Bool, percent: Int) = needsBatteryCheck ? detectBatteryPowerAndPercent() : (false, 100)
        let isDark = detectDarkMode()
        let screens = NSScreen.screens
        let hasBuiltIn = screens.contains { screen in
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(CGDirectDisplayID(num.uint32Value)) != 0
        }
        // Only query CoreAudio when an enabled trigger actually depends on microphone activity;
        // touching AudioObjectGetPropertyData once permanently attaches HALC_ProxyIOContext.
        let micActive = needsMicCheck ? detectMicrophoneActive() : false
        let front = NSWorkspace.shared.frontmostApplication
        let screenSharing = needsScreenSharingCheck ? detectScreenSharingActive(frontmost: front) : false
        let wifiSSID = needsWiFiSSIDCheck ? detectCurrentWiFiSSID() : nil
        let calComps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minuteOfDay = (calComps.hour ?? 0) * 60 + (calComps.minute ?? 0)
        return SystemContextSnapshot(
            isOnBattery: powerInfo.onBattery,
            isDarkMode: isDark,
            screenCount: screens.count,
            hasBuiltInDisplay: hasBuiltIn,
            isMicrophoneActive: micActive,
            isScreenSharingActive: screenSharing,
            frontmostBundleIdentifier: front?.bundleIdentifier,
            frontmostAppName: front?.localizedName,
            batteryPercent: powerInfo.percent,
            currentWiFiSSID: wifiSSID,
            currentMinuteOfDay: minuteOfDay
        )
    }

    private func notifySessionStateChanged(wasInactive: Bool) {
        let nowInactive = isSessionInactive
        guard nowInactive != wasInactive else { return }
        reconcilePollingTimer()
        onSessionActivityChanged?(nowInactive)
        if !nowInactive {
            refreshAndNotifyContext()
            scheduleTwoPhaseTopologySettle()
        }
    }

    private func refreshAndNotifyContext() {
        let updated = captureCurrentContext()
        if updated != currentContext {
            currentContext = updated
            onContextChanged?(updated)
        }
    }

    private func scheduleTwoPhaseTopologySettle() {
        topologyDebounceTask?.cancel()
        topologyDebounceTask = Task { @MainActor [weak self] in
            // Phase 1: 300ms fast alignment
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.refreshAndNotifyContext()
            self?.onWakeOrSpaceChanged?()

            // Phase 2: 1200ms late settle for slow launching apps after dock/wake
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.onWakeOrSpaceChanged?()
        }
    }

    private func setupSystemNotifications() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let frontApp = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Task { @MainActor in
                    guard let self else { return }
                    if self.needsContextPolling {
                        self.refreshAndNotifyContext()
                    } else {
                        let resolved = frontApp ?? NSWorkspace.shared.frontmostApplication
                        var updated = self.currentContext
                        updated.frontmostBundleIdentifier = resolved?.bundleIdentifier
                        updated.frontmostAppName = resolved?.localizedName
                        if updated != self.currentContext {
                            self.currentContext = updated
                            self.onContextChanged?(updated)
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(180))
                    self.onMenuBarOwningAppLayoutSettled?()
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let was = self.isSessionInactive
                    self.isSystemAsleep = true
                    self.notifySessionStateChanged(wasInactive: was)
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let was = self.isSessionInactive
                    self.isSystemAsleep = false
                    self.notifySessionStateChanged(wasInactive: was)
                    self.scheduleTwoPhaseTopologySettle()
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let was = self.isSessionInactive
                    self.areScreensAsleep = true
                    self.notifySessionStateChanged(wasInactive: was)
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let was = self.isSessionInactive
                    self.areScreensAsleep = false
                    self.notifySessionStateChanged(wasInactive: was)
                }
            }
        )

        let distCenter = DistributedNotificationCenter.default()
        observers.append(
            distCenter.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let was = self.isSessionInactive
                    self.isScreenLocked = true
                    self.notifySessionStateChanged(wasInactive: was)
                }
            }
        )
        observers.append(
            distCenter.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let was = self.isSessionInactive
                    self.isScreenLocked = false
                    self.notifySessionStateChanged(wasInactive: was)
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.onWakeOrSpaceChanged?()
                }
            }
        )

        observers.append(
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleTwoPhaseTopologySettle()
                }
            }
        )

        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshAndNotifyContext()
                    self.themeFollowUpTask?.cancel()
                    self.themeFollowUpTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled else { return }
                        self?.refreshAndNotifyContext()
                    }
                }
            }
        )

        // Ice-inspired real-time process & menu bar status-item change monitoring:
        // tracks both regular launches/terminations and background LSUIElement menu bar agents.
        knownRunningPIDs = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        notifiedLaunchPIDs = knownRunningPIDs
        let strategy = MenuBarPlatformStrategy.resolve(
            osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            isMenuBarClientCoreAvailable: NativeAssessmentHidingService.isAvailable
        )
        if strategy.shouldMonitorLayer25WindowList {
            lastMenuBarWindowSignature = Self.currentMenuBarWindowIDs()
        }

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                Task { @MainActor [weak self] in
                    self?.onApplicationWillLaunch?(app)
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.knownRunningPIDs.insert(pid)
                    if self.notifiedLaunchPIDs.insert(pid).inserted {
                        self.onApplicationLaunched?(app)
                    }
                }
            }
        )

        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                let bid = app.bundleIdentifier
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.knownRunningPIDs.remove(pid)
                    self.notifiedLaunchPIDs.remove(pid)
                    self.onApplicationTerminated?(pid, bid)
                }
            }
        )

        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] workspace, _ in
            let currentApps = workspace.runningApplications
            Task { @MainActor [weak self] in
                guard let self else { return }
                let currentPIDs = Set(currentApps.map(\.processIdentifier))
                let addedPIDs = currentPIDs.subtracting(self.knownRunningPIDs)
                let removedPIDs = self.knownRunningPIDs.subtracting(currentPIDs)
                self.knownRunningPIDs = currentPIDs

                for pid in addedPIDs {
                    if self.notifiedLaunchPIDs.insert(pid).inserted,
                       let app = currentApps.first(where: { $0.processIdentifier == pid }) {
                        self.onApplicationLaunched?(app)
                    }
                }
                for pid in removedPIDs {
                    self.notifiedLaunchPIDs.remove(pid)
                    self.onApplicationTerminated?(pid, nil)
                }
            }
        }

        // Ultra-lightweight layer-25 CGWindowID diff watch (Ice cacheItemsIfNeeded pattern):
        // needed only on legacy macOS where third-party status items still expose per-item layer-25 windows.
        if strategy.shouldMonitorLayer25WindowList {
            let watchTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let currentSig = Self.currentMenuBarWindowIDs()
                    if currentSig != self.lastMenuBarWindowSignature {
                        self.lastMenuBarWindowSignature = currentSig
                        self.onMenuBarWindowListChanged?()
                    }
                }
            }
            watchTimer.tolerance = 1.5
            windowWatchTimer = watchTimer
        }
    }

    private func reconcilePollingTimer() {
        if needsContextPolling && !isSessionInactive {
            guard pollingTimer == nil else { return }
            let contextTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshAndNotifyContext() }
            }
            contextTimer.tolerance = 5.0
            pollingTimer = contextTimer
        } else {
            pollingTimer?.invalidate()
            pollingTimer = nil
        }
    }

    private static func currentMenuBarWindowIDs() -> [UInt32] {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let serverIDs = MenuBarCatalogService.windowServerMenuBarWindowIDs()
        let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = serverIDs
        for dict in raw {
            guard let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 25 || layer == 101 else { continue }
            guard let pid = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != myPID else { continue }
            guard let winNum = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value, winNum > 0 else { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 1.5, bounds.height > 4, bounds.width <= 520, bounds.height <= 68 else { continue }
            ids.insert(winNum)
        }
        return ids.sorted()
    }

    private func reconcileEventMonitors() {
        if hoverEnabled {
            if globalMouseMonitor == nil {
                globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                    if SyntheticEventTag.isDouhuaSynthetic(event) { return }
                    let mouseLoc = NSEvent.mouseLocation
                    let inTopBand = Self.isPointInTopMenuStripBand(mouseLoc)
                    if Thread.isMainThread {
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            if inTopBand {
                                self.handleGlobalMouseMoved()
                            } else if self.hoverWorkItem != nil {
                                self.hoverWorkItem?.cancel()
                                self.hoverWorkItem = nil
                            }
                        }
                    } else if inTopBand {
                        Task { @MainActor [weak self] in
                            self?.handleGlobalMouseMoved()
                        }
                    }
                }
            }
        } else {
            hoverWorkItem?.cancel()
            hoverWorkItem = nil
            if let m = globalMouseMonitor {
                NSEvent.removeMonitor(m)
                globalMouseMonitor = nil
            }
        }

        if scrollEnabled {
            if globalScrollMonitor == nil {
                globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
                    if SyntheticEventTag.isDouhuaSynthetic(event) { return }
                    // Ignore trackpad/Magic Mouse momentum inertia so leftover webpage scrolling
                    // does not accidentally reveal the hidden menu bar.
                    guard event.momentumPhase.isEmpty else { return }
                    let delta = event.scrollingDeltaY
                    guard abs(delta) > 6.0 else { return }
                    let mouseLoc = NSEvent.mouseLocation
                    guard Self.isPointInTopMenuStripBand(mouseLoc) else { return }
                    Task { @MainActor [weak self] in
                        self?.handleGlobalScroll(deltaY: delta)
                    }
                }
            }
        } else if let s = globalScrollMonitor {
            NSEvent.removeMonitor(s)
            globalScrollMonitor = nil
        }

        if quickHideGesture.isEnabled {
            if globalOptionRightClickMonitor == nil || installedQuickHideGesture != quickHideGesture {
                if let r = globalOptionRightClickMonitor {
                    NSEvent.removeMonitor(r)
                    globalOptionRightClickMonitor = nil
                }
                let activeGesture = quickHideGesture
                installedQuickHideGesture = activeGesture
                globalOptionRightClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
                    if SyntheticEventTag.isDouhuaSynthetic(event) { return }
                    let flags = event.modifierFlags
                    guard activeGesture.matches(
                        command: flags.contains(.command),
                        option: flags.contains(.option),
                        control: flags.contains(.control),
                        shift: flags.contains(.shift)
                    ) else {
                        return
                    }
                    let loc = NSEvent.mouseLocation
                    guard Self.isPointInTopMenuStripBand(loc) else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.isPointInRightMenuBarArea(loc) else { return }
                        self.onMenuBarOptionRightClick?(loc)
                    }
                }
            }
        } else {
            if let r = globalOptionRightClickMonitor {
                NSEvent.removeMonitor(r)
                globalOptionRightClickMonitor = nil
            }
            installedQuickHideGesture = nil
        }

        if emptyMenuBarClickMode != .disabled {
            if globalEmptyBarLeftClickMonitor == nil {
                globalEmptyBarLeftClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                    if SyntheticEventTag.isDouhuaSynthetic(event) { return }
                    guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return }
                    let loc = NSEvent.mouseLocation
                    guard Self.isPointInTopMenuStripBand(loc) else { return }
                    let clickCount = event.clickCount
                    Task { @MainActor [weak self] in
                        self?.onMenuBarLeftClick?(loc, clickCount)
                    }
                }
            }
        } else if let l = globalEmptyBarLeftClickMonitor {
            NSEvent.removeMonitor(l)
            globalEmptyBarLeftClickMonitor = nil
        }
    }

    private nonisolated static func isPointInTopMenuStripBand(_ point: NSPoint) -> Bool {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                NSScreen.screens.contains { screen in
                    point.x >= screen.frame.minX
                        && point.x <= screen.frame.maxX
                        && point.y >= screen.frame.maxY - 48.0
                        && point.y <= screen.frame.maxY
                }
            }
        }
        return true
    }

    func recordManualDismiss() {
        hoverWorkItem?.cancel()
        hoverWorkItem = nil
        lastDismissCooldownTime = Date()
    }

    private func handleGlobalMouseMoved() {
        guard hoverEnabled else { return }
        let mouseLoc = NSEvent.mouseLocation
        guard isPointNearHoverTarget(mouseLoc) else {
            hoverWorkItem?.cancel()
            hoverWorkItem = nil
            return
        }

        let now = Date()
        guard now.timeIntervalSince(lastHoverTriggerTime) > 3.5,
              now.timeIntervalSince(lastDismissCooldownTime) > 2.5 else { return }
        hoverWorkItem?.cancel()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let latestLoc = NSEvent.mouseLocation
            guard self.isPointNearHoverTarget(latestLoc) else { return }
            self.lastHoverTriggerTime = Date()
            self.onMenuBarHoverTriggered?(latestLoc)
        }
        hoverWorkItem = work
        let clampedDelayMs = min(
            max(hoverDelayMs, DouhuaBarSettings.hoverTriggerDelayRange.lowerBound),
            DouhuaBarSettings.hoverTriggerDelayRange.upperBound
        )
        let delay = Double(clampedDelayMs) / 1000.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func handleGlobalScroll(deltaY: CGFloat) {
        guard scrollEnabled, abs(deltaY) > 6.0 else { return }
        let mouseLoc = NSEvent.mouseLocation
        guard isPointNearScrollTarget(mouseLoc) else { return }
        guard Date().timeIntervalSince(lastScrollTriggerTime) > 0.6 else { return }

        lastScrollTriggerTime = Date()
        onMenuBarScrollTriggered?(deltaY, mouseLoc)
    }

    /// Hover trigger fires tightly over Douhua Bar's own status icon (±4pt tolerance),
    /// mirroring its right-edge offset on secondary displays so multi-monitor hover works cleanly.
    private func isPointNearHoverTarget(_ point: NSPoint) -> Bool {
        isPointNearStatusTriggerTarget(point, tolerance: 4.0)
    }

    /// Scroll trigger fires near Douhua Bar's own status icon (±18pt) instead of across the entire right half
    /// of the menu bar, preventing accidental reveals while scrolling near unrelated menu bar items.
    private func isPointNearScrollTarget(_ point: NSPoint) -> Bool {
        isPointNearStatusTriggerTarget(point, tolerance: 18.0)
    }

    private func isPointNearStatusTriggerTarget(_ point: NSPoint, tolerance: CGFloat) -> Bool {
        guard isPointInRightMenuBarArea(point),
              let pointerScreen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else {
            return false
        }
        if !hideMainStatusIcon,
           let anchor = mainToggleFrameProvider?(),
           let anchorScreen = ScreenMenuBarBounds.appKitScreen(forAppKitRect: anchor) {
            if anchorScreen == pointerScreen {
                return point.x >= anchor.minX - tolerance && point.x <= anchor.maxX + tolerance
            }
            let offsetFromRight = anchorScreen.frame.maxX - anchor.midX
            let mirroredMidX = pointerScreen.frame.maxX - offsetFromRight
            let halfSpan = anchor.width * 0.5 + tolerance
            guard mirroredMidX > pointerScreen.frame.midX - 40 else { return false }
            return point.x >= mirroredMidX - halfSpan && point.x <= mirroredMidX + halfSpan
        }
        if hideMainStatusIcon {
            let minX = max(pointerScreen.frame.midX, pointerScreen.frame.maxX - 420.0)
            let maxX = pointerScreen.frame.maxX - 185.0
            return point.x >= minX && point.x <= maxX
        }
        return false
    }

    private func isPointInRightMenuBarArea(_ point: NSPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main else {
            return false
        }
        let menuBarHeight = max(24.0, screen.frame.maxY - screen.visibleFrame.maxY)
        let inVerticalBand = point.y >= screen.frame.maxY - menuBarHeight && point.y <= screen.frame.maxY
        let inRightHalf = point.x >= screen.frame.midX - 40
        return inVerticalBand && inRightHalf
    }

    private func detectBatteryPowerAndPercent() -> (onBattery: Bool, percent: Int) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return (false, 100)
        }
        var onBattery = false
        var bestPercent = 100
        for ps in sources {
            if let desc = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any] {
                if let state = desc[kIOPSPowerSourceStateKey as String] as? String,
                   state == kIOPSBatteryPowerValue {
                    onBattery = true
                }
                if let current = desc[kIOPSCurrentCapacityKey as String] as? Double,
                   let maxCap = desc[kIOPSMaxCapacityKey as String] as? Double,
                   maxCap > 0 {
                    bestPercent = min(100, max(0, Int(((current / maxCap) * 100.0).rounded())))
                }
            }
        }
        return (onBattery, bestPercent)
    }

    /// Reads the authoritative global `AppleInterfaceStyle` preference first so `.accessory` agents
    /// receive accurate dark/light transitions synchronously on `AppleInterfaceThemeChangedNotification`.
    private func detectDarkMode() -> Bool {
        if let rawStyle = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) {
            if let style = rawStyle as? String {
                return style.caseInsensitiveCompare("Dark") == .orderedSame
            }
            return false
        }
        let appearance = NSApp.effectiveAppearance
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }

    /// Dynamically reads active Wi-Fi SSID via CoreWLAN ONLY when an enabled `.wifiSSID` trigger exists
    /// and Location Services authorization has been granted (required by macOS 14+).
    private func detectCurrentWiFiSSID() -> String? {
        let status = wifiLocationAuthorizationStatus()
        guard status == .authorizedAlways || status == .authorized else { return nil }
        _ = dlopen("/System/Library/Frameworks/CoreWLAN.framework/CoreWLAN", RTLD_LAZY)
        guard let clientClass = NSClassFromString("CWWiFiClient") as? NSObject.Type else {
            return nil
        }
        let sharedSel = NSSelectorFromString("sharedWiFiClient")
        guard clientClass.responds(to: sharedSel),
              let clientObj = clientClass.perform(sharedSel)?.takeUnretainedValue() as? NSObject else {
            return nil
        }
        let ssidSel = NSSelectorFromString("ssid")
        let ifaceSel = NSSelectorFromString("interface")
        if clientObj.responds(to: ifaceSel),
           let ifaceObj = clientObj.perform(ifaceSel)?.takeUnretainedValue() as? NSObject,
           ifaceObj.responds(to: ssidSel),
           let ssid = ifaceObj.perform(ssidSel)?.takeUnretainedValue() as? String,
           !ssid.isEmpty {
            return ssid
        }
        let interfacesSel = NSSelectorFromString("interfaces")
        if clientObj.responds(to: interfacesSel),
           let interfaces = clientObj.perform(interfacesSel)?.takeUnretainedValue() as? NSSet {
            for case let ifaceObj as NSObject in interfaces where ifaceObj.responds(to: ssidSel) {
                if let ssid = ifaceObj.perform(ssidSel)?.takeUnretainedValue() as? String,
                   !ssid.isEmpty {
                    return ssid
                }
            }
        }
        return nil
    }

    private func detectMicrophoneActive() -> Bool {
        var defaultDeviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err1 = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &defaultDeviceID)
        guard err1 == noErr, defaultDeviceID != 0 else { return false }

        var isRunning: UInt32 = 0
        var runSize = UInt32(MemoryLayout<UInt32>.size)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err2 = AudioObjectGetPropertyData(defaultDeviceID, &runAddr, 0, nil, &runSize, &isRunning)
        return err2 == noErr && isRunning != 0
    }

    private func detectScreenSharingActive(frontmost: NSRunningApplication?) -> Bool {
        if let bid = frontmost?.bundleIdentifier, conferencingBundleIDs.contains(bid) {
            return true
        }
        return NSWorkspace.shared.runningApplications.contains {
            guard let bid = $0.bundleIdentifier else { return false }
            return bid == "com.apple.screencaptureui" || bid == "com.apple.iWork.Keynote" || bid == "com.apple.Keynote"
        }
    }
}
