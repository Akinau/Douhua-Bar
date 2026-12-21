import Foundation

/// Pure, unit-testable window filter for menu bar status item scanning.
/// Mirrors Bartender 7's `CGSGetProcessMenuBarWindowList` + Focus overlay filtering
/// while avoiding noisy layer-101 popups/tooltips and cloned status windows.
public enum MenuBarWindowFilter {
    /// Returns true if a window dictionary should be considered a candidate menu bar item.
    public static func shouldAcceptWindow(
        layer: Int,
        ownerName: String,
        windowName: String,
        bundleID: String,
        isInWindowServerMenuBarList: Bool
    ) -> Bool {
        if windowName == "SystemStatusItemClone" {
            return false
        }
        if layer == 24 {
            return false
        }
        if layer == 25 {
            return true
        }
        // Explicitly allow Focus overlay windows (layer 101 owned by Focus with a non-empty name, or Control Center FocusModes).
        if layer == 101 && !windowName.isEmpty && ownerName.compare("Focus", options: .caseInsensitive) == .orderedSame {
            return true
        }
        if bundleID == "com.apple.controlcenter"
            && windowName.localizedCaseInsensitiveContains("FocusModes") {
            return true
        }
        if isInWindowServerMenuBarList && layer != 101 {
            return true
        }
        return false
    }

    /// Returns true when a window qualifies as a Focus Mode supplement window during lightweight on-screen fallback scans.
    public static func isFocusSupplementWindow(
        layer: Int,
        ownerName: String,
        windowName: String,
        bundleID: String
    ) -> Bool {
        if windowName == "SystemStatusItemClone" || layer == 24 {
            return false
        }
        if layer == 101 && !windowName.isEmpty && ownerName.compare("Focus", options: .caseInsensitive) == .orderedSame {
            return true
        }
        if bundleID == "com.apple.controlcenter"
            && windowName.localizedCaseInsensitiveContains("FocusModes") {
            return true
        }
        return false
    }
}
