import AppKit
import Carbon

@main
@MainActor
final class DouhuaBarAppDelegate: NSObject, NSApplicationDelegate {
    private static let shared = DouhuaBarAppDelegate()

    private let appState = AppState()
    private lazy var floatingBarController = FloatingBarController(appState: appState)
    private lazy var commandBarController = CommandBarController(appState: appState)
    private lazy var settingsWindowController = SettingsWindowController(appState: appState)
    private lazy var onboardingWindowController = OnboardingWindowController(appState: appState)
    private lazy var permissionHUDController = PermissionHelperHUDController(appState: appState)
    private lazy var toppingIslandController = ToppingNotchIslandController(appState: appState)

    static func main() {
        let app = NSApplication.shared
        let delegate = shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        appState.onRequestShowFloatingBar = { [weak self] in
            self?.floatingBarController.show()
        }
        appState.onRequestHideFloatingBar = { [weak self] in
            self?.floatingBarController.hide()
        }
        appState.onRequestHideFloatingBarImmediately = { [weak self] in
            self?.floatingBarController.hide(immediate: true)
        }
        appState.onRequestToggleCommandBar = { [weak self] in
            self?.commandBarController.toggle()
        }
        appState.onRequestOpenSettings = { [weak self] in
            self?.settingsWindowController.show()
        }
        appState.onRequestOpenOnboarding = { [weak self] in
            self?.onboardingWindowController.show()
        }
        appState.onRequestCloseManagementWindows = { [weak self] in
            self?.settingsWindowController.closeWindow()
            self?.onboardingWindowController.closeWindow()
            self?.commandBarController.hide()
            self?.permissionHUDController.hide()
            self?.floatingBarController.hide(immediate: true)
            self?.appState.collapseWindowsToMenuBarAccessory()
        }
        appState.onRequestShowPermissionHUD = { [weak self] target in
            self?.permissionHUDController.show(target: target)
        }
        appState.onRequestSyncToppingsIsland = { [weak self] in
            self?.toppingIslandController.sync()
        }
        appState.onRequestPresentToppingNotification = { [weak self] entry in
            self?.toppingIslandController.presentLiveNotification(entry)
        }
        appState.onRequestDismissToppingNotification = { [weak self] id in
            self?.toppingIslandController.dismissLiveBanner(matchingID: id)
        }
        appState.onRequestSyncFloatingBarAppearance = { [weak self] in
            self?.floatingBarController.syncAppearanceIfNeeded()
        }
        appState.isPointerInsideFloatingBarProvider = { [weak self] in
            self?.floatingBarController.isPointerInside ?? false
        }

        appState.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.shutdown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Allow genuine termination when invoked from Douhua Bar's menu, signals, logout/restart/shutdown,
        // or external quit requests (Activity Monitor, AppleScript quit, installers).
        if appState.isExplicitQuitRequested || Self.isExternalOrSystemQuitAppleEvent(hasManagementWindow: appState.isSettingsWindowOpen || appState.isOnboardingWindowOpen) {
            return .terminateNow
        }

        // Quitting from the Dock or pressing Cmd+Q while Settings/Onboarding is open closes windows
        // and retreats cleanly back to the top menu bar instead of killing the background resident utility.
        settingsWindowController.closeWindow()
        onboardingWindowController.closeWindow()
        commandBarController.hide()
        permissionHUDController.hide()
        floatingBarController.hide(immediate: true)
        appState.collapseWindowsToMenuBarAccessory()
        return .terminateCancel
    }

    private static func isExternalOrSystemQuitAppleEvent(hasManagementWindow: Bool) -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return false
        }
        // Any macOS logout/restart/shutdown AppleEvent carries kAEQuitReason (kAEShutDown, kAERestart,
        // kAEReallyLogOut, kAELogOut, kAEShowRestartDialog, kAEShowShutdownDialog, etc.).
        if event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil {
            return true
        }
        if event.eventClass == AEEventClass(kCoreEventClass)
            && event.eventID == AEEventID(kAEQuitApplication) {
            guard hasManagementWindow else {
                return true
            }
            if let senderPIDDesc = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr)) {
                let senderPID = senderPIDDesc.int32Value
                if senderPID != ProcessInfo.processInfo.processIdentifier {
                    let senderBundle = NSRunningApplication(processIdentifier: senderPID)?.bundleIdentifier?.lowercased()
                    if senderBundle != "com.apple.dock" {
                        return true
                    }
                }
            }
        }
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if !appState.settings.hasCompletedOnboarding || !appState.isAccessibilityGranted {
                onboardingWindowController.show()
            } else {
                settingsWindowController.show()
            }
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            appState.handleIncomingURL(url)
        }
    }
}
