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
        var results: [ProcessHygieneMetrics] = []
        let runningApps = NSWorkspace.shared.runningApplications

        for item in items {
            let pid = item.pid
            guard pid > 0 else { continue }

            // Skip essential macOS system processes from bloatware listing.
            if item.bundleIdentifier == "com.apple.controlcenter" ||
               item.bundleIdentifier == "com.apple.systemuiserver" ||
               item.bundleIdentifier == "com.apple.Spotlight" {
                continue
            }

            let groupKey = item.bundleIdentifier.isEmpty
                ? "pid::\(pid)"
                : "bundle::\(item.bundleIdentifier.lowercased())"
            guard seenGroups.insert(groupKey).inserted else { continue }

            var familyPIDs = Set<Int32>([pid])
            if !item.bundleIdentifier.isEmpty {
                let targetLower = item.bundleIdentifier.lowercased()
                for app in runningApps {
                    let appPID = app.processIdentifier
                    guard appPID > 0, let appBid = app.bundleIdentifier, !appBid.isEmpty else { continue }
                    let appLower = appBid.lowercased()
                    if appLower == targetLower || BundleIdentityMatcher.areRelated(targetLower, appLower) {
                        familyPIDs.insert(appPID)
                    }
                }
            }

            var totalMemoryMB = 0.0
            var totalCPUSeconds = 0.0
            for memberPID in familyPIDs {
                let stats = readRusage(pid: memberPID)
                totalMemoryMB += stats.memoryMB
                totalCPUSeconds += stats.cpuSeconds
            }

            let appClicks = items
                .filter { familyPIDs.contains($0.pid) || (!item.bundleIdentifier.isEmpty && $0.bundleIdentifier.lowercased() == item.bundleIdentifier.lowercased()) }
                .reduce(0) { $0 + (clickCounts[$1.key.canonicalID] ?? 0) }

            results.append(
                ProcessHygieneMetrics(
                    pid: pid,
                    appName: item.ownerName,
                    bundleIdentifier: item.bundleIdentifier,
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
        let targetBundle = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var didTerminateAny = false

        if let target = NSRunningApplication(processIdentifier: pid) {
            let tBid = target.bundleIdentifier?.lowercased()
            if tBid != ownBundle && !(tBid?.hasPrefix("com.apple.") ?? false) {
                didTerminateAny = target.terminate() || didTerminateAny
            }
        }

        if let targetBundle,
           !targetBundle.isEmpty,
           targetBundle != ownBundle,
           !targetBundle.hasPrefix("com.apple.") {
            for app in NSWorkspace.shared.runningApplications where app.processIdentifier != pid {
                if app.bundleIdentifier?.lowercased() == targetBundle {
                    didTerminateAny = app.terminate() || didTerminateAny
                }
            }
        }

        return didTerminateAny
    }

    private func readRusage(pid: Int32) -> (memoryMB: Double, cpuSeconds: Double) {
        var info = rusage_info_v4()
        let ret = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePtr)
            }
        }
        guard ret == 0 else { return (0, 0) }
        let memMB = Double(info.ri_phys_footprint) / (1024.0 * 1024.0)
        // Convert Mach absolute time units approximately to seconds using timebase.
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let totalTicks = info.ri_user_time + info.ri_system_time
        let nanos = Double(totalTicks) * Double(tb.numer) / Double(max(1, tb.denom))
        return (memMB, nanos / 1_000_000_000.0)
    }
}
