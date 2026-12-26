import Foundation

/// Per-application compatibility rules ported from Bartender 7 (`GoldenGateIncompatibleAppFilter`,
/// `TahoeMoveEventDriver`, and status-item identity workarounds) plus live macOS 27 verification.
public enum AppCompatibilityRegistry {
    /// Additional macOS system menu bar extras observed in Bartender 7 that must stay
    /// allowlisted and protected from third-party hiding/overflow plans.
    public static let additionalProtectedSystemBundleIDs: Set<String> = [
        "com.apple.screencaptureui",
        "com.apple.SSMenuAgent",
        "com.apple.LocationMenu",
        "com.apple.Passwords.MenuBarExtra",
        "com.apple.weather.menu",
        "com.apple.TextInputMenuAgent",
        "com.apple.Siri",
        "com.apple.Spotlight",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.MenuBarAgent",
        "com.apple.wifi.WiFiAgent",
        "com.apple.AirPlayUIAgent",
        "com.apple.notificationcenterui",
        "com.apple.dock",
        "com.apple.finder",
        "com.apple.Focus",
        "com.apple.FocusSettings",
        "pid.focus"
    ]

    private static let additionalProtectedSystemBundleIDsLower: Set<String> = Set(
        additionalProtectedSystemBundleIDs.map { $0.lowercased() }
    )

    public static func isProtectedSystemBundle(_ bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return additionalProtectedSystemBundleIDsLower.contains(lower)
    }

    private static let nonSystemAppleDesktopHostBundleIDsLower: Set<String> = [
        "com.apple.terminal",
        "com.apple.dt.xcode",
        "com.apple.safari",
        "com.apple.music",
        "com.apple.tv",
        "com.apple.podcasts",
        "com.apple.mail",
        "com.apple.notes",
        "com.apple.reminders",
        "com.apple.ical",
        "com.apple.preview",
        "com.apple.textedit",
        "com.apple.activitymonitor",
        "com.apple.console",
        "com.apple.calculator",
        "com.apple.photos",
        "com.apple.maps",
        "com.apple.freeform",
        "com.apple.iwork.keynote",
        "com.apple.iwork.pages",
        "com.apple.iwork.numbers",
        "com.apple.facetime",
        "com.apple.mobilesms",
        "com.apple.ichat"
    ]

    private static let additionalSystemMenuBarAgentBundleIDsLower: Set<String> = [
        "com.apple.bluetoothuiserver",
        "com.apple.nowplaying",
        "com.apple.nowplayingui",
        "com.apple.audiomidi.menubar",
        "com.apple.accessibility.axvisualsupportagent",
        "com.apple.axvisualsupportagent",
        "com.apple.tccd",
        "com.apple.tmhelperagent",
        "com.apple.backupd-helper",
        "com.apple.scriptmenuapp",
        "com.apple.classicmenubarextra",
        "com.apple.keychain-menu-extra",
        "com.apple.chinesetextconverterservice",
        "com.apple.pressandhold",
        "com.apple.universalaccesscontrol",
        "com.apple.voiceover",
        "com.apple.switchcontrol",
        "com.apple.dwellcontrol"
    ]

    /// Case-insensitive check identifying macOS system menu bar extras and status agents
    /// while excluding Apple desktop/pro apps (Terminal, Xcode, Safari, Final Cut, Logic, QuickTime, etc.).
    public static func isSystemMenuBarBundle(_ bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if additionalProtectedSystemBundleIDsLower.contains(lower)
            || additionalSystemMenuBarAgentBundleIDsLower.contains(lower) {
            return true
        }
        guard lower.hasPrefix("com.apple."),
              !nonSystemAppleDesktopHostBundleIDsLower.contains(lower) else {
            return false
        }
        return lower.hasSuffix("uiserver")
            || lower.hasSuffix("uiagent")
            || lower.hasSuffix("menuagent")
            || lower.hasSuffix("menubarextra")
            || lower.hasSuffix(".menu")
            || lower.hasSuffix(".menuextra")
            || lower.contains(".menuextra.")
            || lower.contains(".controlcenter.")
            || lower.contains(".systemuiserver.")
    }

    /// Apps that fail to materialize reliably under `MBAssessmentModeConfiguration` allowlist swaps
    /// (for example Qt/custom status apps with null bundle paths like `Macs Fan Control` or `Setapp`)
    /// and therefore require briefly suspending the assessment assertion to reveal cleanly.
    private static let assertionSuspensionRevealBundleIDsLower: Set<String> = [
        "com.crystalidea.macsfancontrol",
        "com.setapp.desktopclient"
    ]

    /// Known multi-slot iStat Menus bundle identifiers and Setapp/MAS variants from Bartender 7.
    private static let multiSlotBundleIDsLower: Set<String> = [
        "com.bjango.istatmenus",
        "com.bjango.istatmenus.status",
        "com.bjango.istatmenusstatus",
        "com.bjango.istatmenus-setapp.status",
        "y93tk974at.com.bjango.istatmenus.status.mas"
    ]

    /// Apps whose synthetic PID-targeted events are rejected or ignored (`1Password`, `Bitwarden`,
    /// `Figma`, `Witch`, `Macs Fan Control`) and must be activated with a real cursor/HID click.
    private static let physicalHIDPreferredBundleIDsLower: Set<String> = [
        "com.bitwarden.desktop",
        "com.figma.desktop",
        "com.manytricks.witchdaemon",
        "com.crystalidea.macsfancontrol"
    ]

    /// Special-identity apps (dynamic multi-icon / daemon-owned / protected agents) whose saved keys
    /// must not be collapsed aggressively by single-icon deduplication.
    private static let specialIdentityBundleIDsLower: Set<String> = [
        "com.google.googledrive",
        "com.privateinternetaccess.osx.pia-vpn",
        "com.backblaze.bzbmenu",
        "at.obdev.littlesnitch.agent"
    ]

    public static func requiresAssertionSuspensionToReveal(bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return assertionSuspensionRevealBundleIDsLower.contains(lower)
    }

    public static func isMultiSlotStatusApp(bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return multiSlotBundleIDsLower.contains(lower) || lower.hasPrefix("com.bjango.istatmenus.")
    }

    public static func shouldAvoidAutoYieldInOverflow(bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return isMultiSlotStatusApp(bundleID: lower) || lower == "at.obdev.littlesnitch.agent"
    }

    public static func prefersPhysicalHIDClick(bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("com.1password.1password") || physicalHIDPreferredBundleIDsLower.contains(lower)
    }

    public static func skipPIDClickFallback(bundleID: String) -> Bool {
        prefersPhysicalHIDClick(bundleID: bundleID)
    }

    public static func cursorHoldAfterClickUpMs(bundleID: String) -> UInt64 {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if prefersPhysicalHIDClick(bundleID: lower) || lower.hasSuffix(".helper") {
            return 90
        }
        return 55
    }

    public static func isSpecialIdentityApp(bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return specialIdentityBundleIDsLower.contains(lower) || isMultiSlotStatusApp(bundleID: lower)
    }

    public static func usesShortAppMenuBarWidthHint(bundleID: String) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "io.alacritty" || lower.hasPrefix("com.busymac.")
    }
}
