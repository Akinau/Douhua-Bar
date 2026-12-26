import Foundation
import ServiceManagement

/// Manages Launch at Login using SMAppService.mainApp with LaunchAgent plist fallback for local ad-hoc builds.
@MainActor
final class LaunchAtLoginService {
    private let label = "com.douhuabar.app"

    private var launchAgentURL: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return library
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist", isDirectory: false)
    }

    var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    var isEnabled: Bool {
        if SMAppService.mainApp.status == .enabled {
            return true
        }
        return FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    private func expectedProgramArguments() -> [String] {
        let targetPath = Bundle.main.bundlePath
        let executablePath = Bundle.main.executablePath ?? targetPath
        return targetPath.hasSuffix(".app")
            ? ["/usr/bin/open", "-a", targetPath]
            : [executablePath]
    }

    /// Rewrites stale fallback LaunchAgent plists if the user moved Douhua Bar (e.g. from Downloads to /Applications).
    func reconcileFallbackPlistPathIfNeeded() {
        if SMAppService.mainApp.status == .enabled {
            removeFallbackLaunchAgent()
            return
        }
        guard FileManager.default.fileExists(atPath: launchAgentURL.path),
              let data = try? Data(contentsOf: launchAgentURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return
        }
        let existingArgs = plist["ProgramArguments"] as? [String] ?? []
        let expected = expectedProgramArguments()
        if existingArgs != expected {
            _ = writeFallbackLaunchAgent()
        }
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        if enabled {
            // Try modern macOS Login Item registration first.
            do {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
                removeFallbackLaunchAgent()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                    return false
                }
                return SMAppService.mainApp.status == .enabled
            } catch {
                // Ad-hoc / non-/Applications bundles may fall back cleanly to a user LaunchAgent plist.
                return writeFallbackLaunchAgent()
            }
        } else {
            try? SMAppService.mainApp.unregister()
            removeFallbackLaunchAgent()
            return !isEnabled
        }
    }

    private func writeFallbackLaunchAgent() -> Bool {
        let programArgs = expectedProgramArguments()

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": programArgs,
            "RunAtLoad": true,
            "KeepAlive": false
        ]

        do {
            let dir = launchAgentURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: launchAgentURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func removeFallbackLaunchAgent() {
        try? FileManager.default.removeItem(at: launchAgentURL)
    }
}
