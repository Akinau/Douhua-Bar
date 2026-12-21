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

    var isEnabled: Bool {
        if SMAppService.mainApp.status == .enabled {
            return true
        }
        return FileManager.default.fileExists(atPath: launchAgentURL.path)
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
        let targetPath = Bundle.main.bundlePath
        let executablePath = Bundle.main.executablePath ?? targetPath
        let programArgs: [String] = targetPath.hasSuffix(".app")
            ? ["/usr/bin/open", "-a", targetPath]
            : [executablePath]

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
