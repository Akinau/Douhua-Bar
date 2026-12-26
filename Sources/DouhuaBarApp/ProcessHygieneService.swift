import AppKit
import Darwin
import DouhuaBarCore

/// On-demand process memory & CPU usage reader via Darwin `proc_pid_rusage` (0 background overhead).
@MainActor
final class ProcessHygieneService {

    func collectMetrics(
        from items: [MenuBarItemSnapshot],
        clickCounts: [String: Int]
    ) -> [ProcessHygieneMetrics] {
        var seenGroups = Set<String>()
        var seenPIDs = Set<Int32>()
        var results: [ProcessHygieneMetrics] = []
        let runningApps = NSWorkspace.shared.runningApplications

        for item in items {
            let pid = item.pid
            guard pid > 0, !seenPIDs.contains(pid) else { continue }

            // Skip essential macOS system processes from bloatware listing.
            if item.isSystemItem || item.bundleIdentifier.lowercased().hasPrefix("com.apple.") {
                continue
            }

            let rawLower = item.bundleIdentifier.lowercased()
            let baseLower = BundleIdentityMatcher.parentBundleIdentifier(for: item.bundleIdentifier)?.lowercased() ?? rawLower
            let groupKey = baseLower.isEmpty
                ? "pid::\(pid)"
                : "family::\(baseLower)"
            guard seenGroups.insert(groupKey).inserted else { continue }

            var familyPIDs = Set<Int32>([pid])
            var displayPID = pid
            var displayName = item.ownerName
            var displayBundleID = item.bundleIdentifier
            if !baseLower.isEmpty {
                for app in runningApps {
                    let appPID = app.processIdentifier
                    guard appPID > 0, let appBid = app.bundleIdentifier, !appBid.isEmpty else { continue }
                    let appLower = appBid.lowercased()
                    if appLower == baseLower || appLower == rawLower || BundleIdentityMatcher.isDirectCompanionHelper(baseLower, appLower) {
                        familyPIDs.insert(appPID)
                        if appLower == baseLower && rawLower != baseLower {
                            displayPID = appPID
                            displayName = app.localizedName ?? displayName
                            displayBundleID = appBid
                        }
                    }
                }
            }
            seenPIDs.formUnion(familyPIDs)

            var totalMemoryMB = 0.0
            var totalCPUSeconds = 0.0
            for memberPID in familyPIDs {
                let stats = readRusage(pid: memberPID)
                totalMemoryMB += stats.memoryMB
                totalCPUSeconds += stats.cpuSeconds
            }

            let appClicks = items
                .filter { candidate in
                    familyPIDs.contains(candidate.pid)
                        || (!baseLower.isEmpty && (candidate.bundleIdentifier.lowercased() == baseLower
                            || BundleIdentityMatcher.isDirectCompanionHelper(baseLower, candidate.bundleIdentifier)))
                }
                .reduce(0) { $0 + (clickCounts[$1.key.canonicalID] ?? 0) }

            results.append(
                ProcessHygieneMetrics(
                    pid: displayPID,
                    appName: displayName,
                    bundleIdentifier: displayBundleID,
                    memoryMB: totalMemoryMB,
                    cpuSeconds: totalCPUSeconds,
                    clickCount: appClicks
                )
            )
        }

        return results.sorted { $0.memoryMB > $1.memoryMB }
    }

    func terminateApp(pid: Int32, bundleIdentifier: String? = nil) -> Bool {
        let ownBundle = Bundle.main.bundleIdentifier?.lowercased()
        let rawTarget = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetFamilyRoot = rawTarget.flatMap { bid -> String? in
            guard !bid.isEmpty else { return nil }
            return BundleIdentityMatcher.parentBundleIdentifier(for: bid)?.lowercased() ?? bid
        }
        var didTerminateAny = false

        if let target = NSRunningApplication(processIdentifier: pid) {
            let tBid = target.bundleIdentifier?.lowercased()
            if tBid != ownBundle && !(tBid?.hasPrefix("com.apple.") ?? false) {
                didTerminateAny = target.terminate() || didTerminateAny
            }
        }

        if let targetFamilyRoot,
           !targetFamilyRoot.isEmpty,
           targetFamilyRoot != ownBundle,
           !targetFamilyRoot.hasPrefix("com.apple.") {
            for app in NSWorkspace.shared.runningApplications where app.processIdentifier != pid {
                guard let appBid = app.bundleIdentifier?.lowercased(),
                      appBid != ownBundle,
                      !appBid.hasPrefix("com.apple.") else {
                    continue
                }
                if appBid == targetFamilyRoot
                    || appBid == rawTarget
                    || BundleIdentityMatcher.isDirectCompanionHelper(appBid, targetFamilyRoot) {
                    didTerminateAny = app.terminate() || didTerminateAny
                }
            }
        }

        return didTerminateAny
    }

    private static let machTimebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb
    }()

    private func readRusage(pid: Int32) -> (memoryMB: Double, cpuSeconds: Double) {
        var info = rusage_info_v4()
        let ret = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePtr)
            }
        }
        guard ret == 0 else { return (0, 0) }
        let memMB = Double(info.ri_phys_footprint) / (1024.0 * 1024.0)
        // Convert Mach absolute time units approximately to seconds using cached timebase.
        let tb = Self.machTimebase
        let totalTicks = info.ri_user_time + info.ri_system_time
        let nanos = Double(totalTicks) * Double(tb.numer) / Double(max(1, tb.denom))
        return (memMB, nanos / 1_000_000_000.0)
    }
}
