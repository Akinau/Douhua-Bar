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

    /// Sentinel rect guaranteed to sit outside every connected display (including left-arranged negative-X screens).
    static func offscreenSentinelRect(validScreenMinX: Double? = nil) -> CGRect {
        let floorX = min(0.0, validScreenMinX ?? minQuartzX()) - 10_000.0
        return CGRect(x: floorX, y: -10_000.0, width: 24.0, height: 24.0)
    }

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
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

    struct ScreenTopBarZones: Sendable {
        let screenMinX: Double
        let screenMaxX: Double
        let hasPhysicalNotch: Bool
        let notchLeftMaxX: Double
        let notchRightMinX: Double

        var rightOfNotchFloorX: Double {
            hasPhysicalNotch ? (notchRightMinX + 2.0) : (screenMinX + 2.0)
        }

        func intersectsPhysicalNotch(_ rect: CGRect) -> Bool {
            hasPhysicalNotch
                && Double(rect.minX) < notchRightMinX + 4.0
                && Double(rect.maxX) > notchLeftMaxX - 2.0
        }

        func isCleanlyLeftOfNotch(_ rect: CGRect) -> Bool {
            hasPhysicalNotch
                && Double(rect.minX) >= screenMinX + 4.0
                && Double(rect.maxX) <= notchLeftMaxX - 2.0
        }
    }

    /// Resolves screen-relative menu bar & notch geometry for a Quartz rect (or main screen fallback).
    static func topBarZones(
        forQuartzRect rect: CGRect? = nil,
        in screens: [NSScreen] = NSScreen.screens
    ) -> ScreenTopBarZones {
        let screen = rect.flatMap { quartzScreen(for: $0, in: screens) }
            ?? NSScreen.main
            ?? screens.first
        guard let screen else {
            return ScreenTopBarZones(
                screenMinX: 0.0,
                screenMaxX: 1440.0,
                hasPhysicalNotch: false,
                notchLeftMaxX: 0.0,
                notchRightMinX: 0.0
            )
        }
        let minX = Double(screen.frame.minX)
        let maxX = Double(screen.frame.maxX)
        if let auxR = screen.auxiliaryTopRightArea {
            let auxLMax = Double(screen.auxiliaryTopLeftArea?.maxX ?? screen.frame.minX)
            return ScreenTopBarZones(
                screenMinX: minX,
                screenMaxX: maxX,
                hasPhysicalNotch: true,
                notchLeftMaxX: auxLMax,
                notchRightMinX: Double(auxR.minX)
            )
        }
        return ScreenTopBarZones(
            screenMinX: minX,
            screenMaxX: maxX,
            hasPhysicalNotch: false,
            notchLeftMaxX: minX,
            notchRightMinX: minX
        )
    }

    /// Returns the rightmost edge of any `<<` overflow indicator strictly on the SAME display as `itemRect`.
    static func sameScreenOverflowRightEdge(
        for itemRect: CGRect,
        overflowFrames: [CGRect],
        in screens: [NSScreen] = NSScreen.screens
    ) -> Double? {
        guard !overflowFrames.isEmpty,
              let itemScreen = quartzScreen(for: itemRect, in: screens) else {
            return nil
        }
        return overflowFrames
            .filter { quartzScreen(for: $0, in: screens) === itemScreen }
            .map { Double($0.maxX) }
            .max()
    }

    /// Returns true if a Quartz-coordinate CGRect falls within any connected screen's X and Y bounds.
    static func isOnscreen(_ rect: CGRect) -> Bool {
        guard rect.width > 1.5 else { return false }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect.minX >= -2.0 }
        return quartzScreen(for: rect, in: screens) != nil
    }

    /// Snapshots all connected screens in global Quartz (top-left origin) display coordinates.
    static func allQuartzFrames(in screens: [NSScreen] = NSScreen.screens) -> [CGRect] {
        guard let primaryH = screens.first?.frame.height else { return [] }
        return screens.map { quartzFrame(of: $0, primaryHeight: primaryH) }
    }

    /// Thread-safe active display bounds in global Quartz coordinates via CoreGraphics.
    nonisolated static func activeDisplayQuartzFrames() -> [CGRect] {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        if CGGetActiveDisplayList(16, &displayIDs, &displayCount) == .success && displayCount > 0 {
            return displayIDs.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
        }
        return [CGDisplayBounds(CGMainDisplayID())]
    }

    /// Returns true when an AppKit-coordinate point lies inside the top menu bar band of the display containing it.
    static func isAppKitPointInMenuBar(
        _ appKitPoint: NSPoint,
        bandHeight: CGFloat = 44.0,
        in screens: [NSScreen] = NSScreen.screens
    ) -> Bool {
        guard let screen = screens.first(where: { $0.frame.insetBy(dx: -1.0, dy: -2.0).contains(appKitPoint) })
            ?? NSScreen.main
            ?? screens.first else {
            return false
        }
        return appKitPoint.y >= screen.frame.maxY - bandHeight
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

    private nonisolated static let pidToBundleLock = OSAllocatedUnfairLock<[Int32: (bundleID: String?, checkedAt: TimeInterval)]>(initialState: [:])
    private nonisolated static let pidToBundlePruneThreshold = 512
    private nonisolated static let pidToBundleLimit = 4096

    nonisolated private static func isPIDAlive(_ pid: Int32) -> Bool {
        pid > 0 && (Darwin.kill(pid, 0) == 0 || Darwin.errno == EPERM)
    }

    nonisolated static func isProcessAlive(_ pid: Int32) -> Bool {
        isPIDAlive(pid)
    }

    nonisolated static func pids(forBundleIDs bundleIDs: [String]) -> Set<Int32> {
        let wantedLower = Set(bundleIDs.map { $0.lowercased() })
        var (result, matchedLower): (Set<Int32>, Set<String>) = pidToBundleLock.withLock { map in
            var found = Set<Int32>()
            var matched = Set<String>()
            for (pid, entry) in map {
                guard let bid = entry.bundleID?.lowercased(),
                      wantedLower.contains(bid),
                      isPIDAlive(pid) else {
                    continue
                }
                found.insert(pid)
                matched.insert(bid)
            }
            return (found, matched)
        }
        let missing = bundleIDs.filter { !matchedLower.contains($0.lowercased()) }
        if !missing.isEmpty {
            let now = ProcessInfo.processInfo.systemUptime
            var seeded: [(Int32, String)] = []
            for bid in missing {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bid) where !app.isTerminated {
                    let pid = app.processIdentifier
                    result.insert(pid)
                    matchedLower.insert(bid.lowercased())
                    if let resolved = app.bundleIdentifier, !resolved.isEmpty {
                        seeded.append((pid, resolved))
                    }
                }
            }
            if !seeded.isEmpty {
                let immutableSeeded = seeded
                pidToBundleLock.withLock { map in
                    for (pid, resolved) in immutableSeeded {
                        map[pid] = (resolved, now)
                    }
                }
            }
        }
        return result
    }

    private static func shouldPreferEntry(existing: Entry?, candidate: Entry) -> Bool {
        guard let existing else { return true }
        if existing.activationPolicy != .prohibited && candidate.activationPolicy == .prohibited {
            return false
        }
        return true
    }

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
            bundleIDs.insert(bid)
            if Self.shouldPreferEntry(existing: entriesByBundleLower[lower], candidate: entry) {
                entriesByBundleLower[lower] = entry
                if let path = entry.bundlePath {
                    appPathsByBundleLower[lower] = path
                }
                if let execPath = entry.executablePath {
                    executablePathsByBundleLower[lower] = execPath
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            Self.pidToBundleLock.withLock { $0[pid] = (bid, now) }
        }
    }

    func pruneExitedProcesses() {
        let deadPIDs = entriesByPID.keys.filter { !Self.isPIDAlive($0) }
        for pid in deadPIDs {
            recordTermination(pid: pid)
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
            let matches = entriesByPID.values.filter {
                $0.bundleIdentifier?.caseInsensitiveCompare(bid) == .orderedSame
            }
            let preferredPool = matches.filter { $0.activationPolicy != .prohibited }
            let survivingPool = preferredPool.isEmpty ? matches : preferredPool
            let surviving = survivingPool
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
            if Self.isPIDAlive(pid) {
                return cached
            }
            recordTermination(pid: pid)
        }
        if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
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
                bundleIDs.insert(bid)
                if Self.shouldPreferEntry(existing: entriesByBundleLower[lower], candidate: entry) {
                    entriesByBundleLower[lower] = entry
                    if let path = entry.bundlePath {
                        appPathsByBundleLower[lower] = path
                    }
                    if let execPath = entry.executablePath {
                        executablePathsByBundleLower[lower] = execPath
                    }
                }
                let now = ProcessInfo.processInfo.systemUptime
                Self.pidToBundleLock.withLock { $0[pid] = (bid, now) }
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

    /// Thread-safe PID -> bundleIdentifier lookup with genuine negative caching and dead-PID eviction.
    nonisolated static func bundleID(forPID pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let hit = pidToBundleLock.withLock({ $0[pid] }) {
            if isPIDAlive(pid) || (hit.bundleID == nil && now - hit.checkedAt < 5.0) {
                return hit.bundleID
            }
            pidToBundleLock.withLock { _ = $0.removeValue(forKey: pid) }
        }
        let app = NSRunningApplication(processIdentifier: pid)
        let resolved: String? = (app?.isTerminated == false) ? app?.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } : nil
        pidToBundleLock.withLock { map in
            if map.count >= pidToBundlePruneThreshold {
                let stale = map.keys.filter { !isPIDAlive($0) }
                for deadPID in stale {
                    map.removeValue(forKey: deadPID)
                }
            }
            if map.count >= pidToBundleLimit {
                map.removeAll(keepingCapacity: true)
            }
            map[pid] = (resolved, now)
        }
        return resolved
    }

    private func rebuild() {
        var byPID: [Int32: Entry] = [:]
        var byBundleLower: [String: Entry] = [:]
        var ids: Set<String> = []
        var paths: [String: String] = [:]
        var execPaths: [String: String] = [:]
        var pidMap: [Int32: (bundleID: String?, checkedAt: TimeInterval)] = [:]
        let now = ProcessInfo.processInfo.systemUptime

        let apps = NSWorkspace.shared.runningApplications
        byPID.reserveCapacity(apps.count)
        pidMap.reserveCapacity(apps.count)

        for app in apps where !app.isTerminated {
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
            if let bid, !bid.isEmpty {
                let lower = bid.lowercased()
                ids.insert(bid)
                pidMap[pid] = (bid, now)
                if Self.shouldPreferEntry(existing: byBundleLower[lower], candidate: entry) {
                    byBundleLower[lower] = entry
                    if let path = entry.bundlePath {
                        paths[lower] = path
                    }
                    if let execPath = entry.executablePath {
                        execPaths[lower] = execPath
                    }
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
