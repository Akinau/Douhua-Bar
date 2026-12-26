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

    /// Converts an AppKit screen frame into global Quartz (top-left origin) display coordinates.
    static func quartzFrame(of screen: NSScreen, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: screen.frame.minX,
            y: primaryHeight - screen.frame.maxY,
            width: screen.frame.width,
            height: screen.frame.height
        )
    }

    /// Resolves the NSScreen containing a Quartz-coordinate rect (checks both X and Y so vertically stacked displays never mix).
    static func quartzScreen(for rect: CGRect, in screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        guard !screens.isEmpty else { return nil }
        let primaryH = screens[0].frame.height
        var containingFallback: NSScreen?
        for screen in screens {
            let qFrame = quartzFrame(of: screen, primaryHeight: primaryH)
            let matchesX = qFrame.minX - 2.0 <= rect.midX && rect.midX <= qFrame.maxX + 2.0
            guard matchesX else { continue }
            if qFrame.minY - 16.0 <= rect.midY && rect.midY <= qFrame.minY + 96.0 {
                return screen
            }
            if containingFallback == nil && qFrame.minY - 16.0 <= rect.midY && rect.midY <= qFrame.maxY + 16.0 {
                containingFallback = screen
            }
        }
        return containingFallback
    }

    /// Resolves the NSScreen intersecting an AppKit-coordinate frame (such as `NSWindow.frame`).
    static func appKitScreen(forAppKitRect rect: CGRect, in screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        guard rect.width > 1.5 else { return nil }
        return screens.first { $0.frame.insetBy(dx: -2.0, dy: -4.0).intersects(rect) }
    }

    /// Returns true if a Quartz-coordinate menu bar item falls within any connected screen's X and Y bounds.
    static func isOnscreen(_ rect: CodableRect) -> Bool {
        guard rect.width > 1.5 else { return false }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect.x >= -2.0 }
        return quartzScreen(for: rect.cgRect, in: screens) != nil
    }

    /// Returns true if a Quartz-coordinate CGRect falls within any connected screen's X and Y bounds.
    static func isOnscreen(_ rect: CGRect) -> Bool {
        guard rect.width > 1.5 else { return false }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect.minX >= -2.0 }
        return quartzScreen(for: rect, in: screens) != nil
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

    private nonisolated static let pidToBundleLock = OSAllocatedUnfairLock<[Int32: String?]>(initialState: [:])
    private nonisolated static let pidToBundleLimit = 4096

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
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                if let app {
                    self?.recordLaunch(app)
                } else {
                    self?.rebuild()
                }
            }
        }
        terminateObserver = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor in
                if let pid, pid > 0 {
                    self?.recordTermination(pid: pid)
                } else {
                    self?.rebuild()
                }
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
        guard let removed = entriesByPID.removeValue(forKey: pid) else {
            Self.pidToBundleLock.withLock { _ = $0.removeValue(forKey: pid) }
            return
        }
        Self.pidToBundleLock.withLock { _ = $0.removeValue(forKey: pid) }
        if let bid = removed.bundleIdentifier, !bid.isEmpty {
            let lower = bid.lowercased()
            let surviving = entriesByPID.values
                .filter { $0.bundleIdentifier?.caseInsensitiveCompare(bid) == .orderedSame }
                .sorted { lhs, rhs in
                    let lDate = lhs.launchDate ?? .distantPast
                    let rDate = rhs.launchDate ?? .distantPast
                    if lDate != rDate { return lDate < rDate }
                    return lhs.pid < rhs.pid
                }
                .first
            if let surviving {
                entriesByBundleLower[lower] = surviving
                if let path = surviving.bundlePath {
                    appPathsByBundleLower[lower] = path
                } else {
                    appPathsByBundleLower.removeValue(forKey: lower)
                }
                if let execPath = surviving.executablePath {
                    executablePathsByBundleLower[lower] = execPath
                } else {
                    executablePathsByBundleLower.removeValue(forKey: lower)
                }
            } else {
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

    /// Thread-safe PID -> bundleIdentifier lookup with negative caching for bundle-less daemons.
    nonisolated static func bundleID(forPID pid: Int32) -> String? {
        if let cached = pidToBundleLock.withLock({ $0[pid] }) {
            return cached
        }
        let resolved = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        pidToBundleLock.withLock { map in
            if map.count >= pidToBundleLimit {
                map.removeAll(keepingCapacity: true)
            }
            map[pid] = resolved
        }
        return resolved
    }

    private func rebuild() {
        var byPID: [Int32: Entry] = [:]
        var byBundleLower: [String: Entry] = [:]
        var ids: Set<String> = []
        var paths: [String: String] = [:]
        var execPaths: [String: String] = [:]
        var pidMap: [Int32: String?] = [:]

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
