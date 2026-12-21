import AppKit
import DouhuaBarCore
import Foundation
import os

/// Multi-display-safe menu bar coordinate helpers (supports displays positioned to the left of the primary display with negative X).
@MainActor
enum AppKitTooltipCleaner {
    /// Clears AppKit tooltip tracking on a root view and closes any stranded `NSToolTipPanel` (`layer=103`) windows.
    static func dismissStrandedToolTipWindows(clearingRootView rootView: NSView? = nil) {
        rootView?.removeAllToolTips()
        for win in NSApp.windows {
            let cls = NSStringFromClass(type(of: win))
            if cls.localizedCaseInsensitiveContains("ToolTip") || win.level.rawValue == 103 {
                win.orderOut(nil)
            }
        }
    }
}

@MainActor
enum ScreenMenuBarBounds {
    /// Minimum X coordinate across all connected screens in global screen space.
    static func minQuartzX() -> Double {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return 0.0 }
        return screens.map { Double($0.frame.minX) }.min() ?? 0.0
    }

    /// Returns true if a menu bar item's horizontal center falls within any connected screen's horizontal span.
    static func isOnscreen(_ rect: CodableRect) -> Bool {
        guard rect.width > 1.5 else { return false }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect.x >= -2.0 }
        return screens.contains { screen in
            Double(screen.frame.minX) - 2.0 <= rect.midX && rect.midX <= Double(screen.frame.maxX) + 2.0
        }
    }

    /// Returns true if a CGRect's horizontal center falls within any connected screen's horizontal span.
    static func isOnscreen(_ rect: CGRect) -> Bool {
        guard rect.width > 1.5 else { return false }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect.minX >= -2.0 }
        return screens.contains { screen in
            screen.frame.minX - 2.0 <= rect.midX && rect.midX <= screen.frame.maxX + 2.0
        }
    }
}

/// Event-driven cache of `NSWorkspace.shared.runningApplications` to avoid repeated IPC/LaunchServices snapshots
/// on every scan tick, plus a lock-protected PID -> bundleID map for off-main CGWindowList scanning.
@MainActor
final class RunningAppCache {
    struct Entry: Sendable {
        let pid: Int32
        let bundleIdentifier: String?
        let localizedName: String?
        let executablePath: String?
        let bundlePath: String?
        let launchDate: Date?
        let activationPolicy: NSApplication.ActivationPolicy
    }

    static let shared = RunningAppCache()

    private nonisolated static let pidToBundleLock = OSAllocatedUnfairLock<[Int32: String]>(initialState: [:])

    private(set) var entriesByPID: [Int32: Entry] = [:]
    private(set) var entriesByBundleLower: [String: Entry] = [:]
    private(set) var bundleIDs: Set<String> = []
    private(set) var appPathsByBundleLower: [String: String] = [:]
    private(set) var executablePathsByBundleLower: [String: String] = [:]

    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    private init() {
        rebuild()
        let nc = NSWorkspace.shared.notificationCenter
        launchObserver = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rebuild()
            }
        }
        terminateObserver = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rebuild()
            }
        }
    }

    func invalidate() {
        rebuild()
    }

    func recordLaunch(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid > 0 else { return }
        let entry = Entry(
            pid: pid,
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName,
            executablePath: app.executableURL?.path,
            bundlePath: app.bundleURL?.path,
            launchDate: app.launchDate,
            activationPolicy: app.activationPolicy
        )
        entriesByPID[pid] = entry
        if let bid = entry.bundleIdentifier, !bid.isEmpty {
            let lower = bid.lowercased()
            entriesByBundleLower[lower] = entry
            bundleIDs.insert(bid)
            if let path = entry.bundlePath {
                appPathsByBundleLower[lower] = path
            }
            if let execPath = entry.executablePath {
                executablePathsByBundleLower[lower] = execPath
            }
            Self.pidToBundleLock.withLock { $0[pid] = bid }
        }
    }

    func recordTermination(pid: Int32) {
        guard let removed = entriesByPID.removeValue(forKey: pid) else { return }
        Self.pidToBundleLock.withLock { _ = $0.removeValue(forKey: pid) }
        if let bid = removed.bundleIdentifier, !bid.isEmpty {
            let stillRunningSameBundle = entriesByPID.values.contains {
                $0.bundleIdentifier?.caseInsensitiveCompare(bid) == .orderedSame
            }
            if !stillRunningSameBundle {
                let lower = bid.lowercased()
                entriesByBundleLower.removeValue(forKey: lower)
                bundleIDs.remove(bid)
                appPathsByBundleLower.removeValue(forKey: lower)
                executablePathsByBundleLower.removeValue(forKey: lower)
            }
        }
    }

    func entry(forPID pid: Int32) -> Entry? {
        if let cached = entriesByPID[pid] {
            return cached
        }
        if let app = NSRunningApplication(processIdentifier: pid) {
            let entry = Entry(
                pid: pid,
                bundleIdentifier: app.bundleIdentifier,
                localizedName: app.localizedName,
                executablePath: app.executableURL?.path,
                bundlePath: app.bundleURL?.path,
                launchDate: app.launchDate,
                activationPolicy: app.activationPolicy
            )
            entriesByPID[pid] = entry
            if let bid = entry.bundleIdentifier {
                let lower = bid.lowercased()
                entriesByBundleLower[lower] = entry
                bundleIDs.insert(bid)
                if let path = entry.bundlePath {
                    appPathsByBundleLower[lower] = path
                }
                if let execPath = entry.executablePath {
                    executablePathsByBundleLower[lower] = execPath
                }
                Self.pidToBundleLock.withLock { $0[pid] = bid }
            }
            return entry
        }
        return nil
    }

    /// Returns all non-terminated running entries for `bundleID` (case-insensitive) ordered chronologically by launch time then PID.
    /// When at least one entry is `.regular` or `.accessory`, `.prohibited` background XPC/helper subprocesses are excluded.
    func orderedInstanceEntries(forBundleID bundleID: String) -> [Entry] {
        guard !bundleID.isEmpty else { return [] }
        let matches = entriesByPID.values.filter {
            $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
        }
        guard !matches.isEmpty else { return [] }
        let uiCandidates = matches.filter { $0.activationPolicy != .prohibited }
        let effective = uiCandidates.isEmpty ? matches : uiCandidates
        return effective.sorted { lhs, rhs in
            let lDate = lhs.launchDate ?? .distantPast
            let rDate = rhs.launchDate ?? .distantPast
            if lDate != rDate { return lDate < rDate }
            return lhs.pid < rhs.pid
        }
    }

    /// Thread-safe PID -> bundleIdentifier lookup for background CGWindowList helpers.
    nonisolated static func bundleID(forPID pid: Int32) -> String? {
        if let cached = pidToBundleLock.withLock({ $0[pid] }) {
            return cached
        }
        if let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier {
            pidToBundleLock.withLock { $0[pid] = bid }
            return bid
        }
        return nil
    }

    private func rebuild() {
        var byPID: [Int32: Entry] = [:]
        var byBundleLower: [String: Entry] = [:]
        var ids: Set<String> = []
        var paths: [String: String] = [:]
        var execPaths: [String: String] = [:]
        var pidMap: [Int32: String] = [:]

        let apps = NSWorkspace.shared.runningApplications
        byPID.reserveCapacity(apps.count)
        pidMap.reserveCapacity(apps.count)

        for app in apps {
            let pid = app.processIdentifier
            let bid = app.bundleIdentifier
            let entry = Entry(
                pid: pid,
                bundleIdentifier: bid,
                localizedName: app.localizedName,
                executablePath: app.executableURL?.path,
                bundlePath: app.bundleURL?.path,
                launchDate: app.launchDate,
                activationPolicy: app.activationPolicy
            )
            byPID[pid] = entry
            if let bid {
                let lower = bid.lowercased()
                byBundleLower[lower] = entry
                ids.insert(bid)
                pidMap[pid] = bid
                if let path = entry.bundlePath {
                    paths[lower] = path
                }
                if let execPath = entry.executablePath {
                    execPaths[lower] = execPath
                }
            }
        }

        entriesByPID = byPID
        entriesByBundleLower = byBundleLower
        bundleIDs = ids
        appPathsByBundleLower = paths
        executablePathsByBundleLower = execPaths
        let immutablePidMap = pidMap
        Self.pidToBundleLock.withLock { $0 = immutablePidMap }
    }
}
