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
