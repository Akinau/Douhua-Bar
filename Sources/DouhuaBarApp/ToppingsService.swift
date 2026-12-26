import AppKit
import Darwin
import Foundation
import Observation
import DouhuaBarCore

/// Modular optional extensions ("Douhua Toppings"): strictly 0 memory/timers/sockets when disabled.
@MainActor
@Observable
final class ToppingsService {
    var stagedFiles: [URL] = []
    var agentEntries: [AgentStatusEntry] = []
    var devPorts: [DevPortInfo] = []

    /// Fired whenever an actionable live notification arrives (socket, URL, test, or newly started dev port).
    @ObservationIgnored var onLiveNotificationArrived: ((AgentStatusEntry) -> Void)?
    /// Fired when a notification is dismissed (`id`) or all pushed notifications are cleared (`nil`).
    @ObservationIgnored var onLiveNotificationDismissed: ((String?) -> Void)?
    @ObservationIgnored var currentL10n: L10n = L10n(language: .system)

    private var pushedAgentEntries: [AgentStatusEntry] = []
    private var knownDevPorts: [Int: DevPortInfo] = [:]
    private var knownCLIAgents: [String: AgentStatusEntry] = [:]
    private var dismissedAutoIDs: Set<String> = []
    private var activeLongBuildTasks: [Int32: (label: String, startedAt: Date, startTvSec: UInt64)] = [:]
    private var buildWatchTimer: Timer?
    private var hasCompletedInitialPortBaseline = false
    private var isAIAgentHubEnabled = false
    private var lastSyncedToppings: Set<ToppingIdentifier>?
    private var isScanningPorts = false
    private var portScanGeneration: UInt64 = 0
    private var toppingsUIVisibleSources = Set<String>()
    private var lastPortRefreshDate: Date = .distantPast
    private var devPortMonitorTimer: Timer?
    private var devPortScanTask: Task<Void, Never>?

    func setToppingsUIVisible(_ visible: Bool, source: String) {
        let wasVisible = !toppingsUIVisibleSources.isEmpty
        if visible {
            toppingsUIVisibleSources.insert(source)
        } else {
            toppingsUIVisibleSources.remove(source)
        }
        let isVisibleNow = !toppingsUIVisibleSources.isEmpty
        guard isAIAgentHubEnabled else { return }
        if wasVisible != isVisibleNow {
            rescheduleDevPortMonitorTimer()
            if isVisibleNow {
                refreshDevPorts(force: false)
            }
        }
    }

    var hasDismissibleNotifications: Bool {
        !pushedAgentEntries.isEmpty
    }

    private var socketFD: Int32 = -1
    private var activeSocketPath: String?
    private var socketReadSource: DispatchSourceRead?
    private let socketQueue = DispatchQueue(label: "com.douhuabar.toppings.socket", qos: .utility)
    private let socketClientQueue = DispatchQueue(label: "com.douhuabar.toppings.socket.clients", qos: .utility, attributes: .concurrent)
    private let socketClientSemaphore = DispatchSemaphore(value: 4)
    @ObservationIgnored private var activeAlertSound: NSSound?

    /// Dynamically discovers installed macOS system sounds in /System/Library/Sounds.
    static let availableSystemSounds: [String] = {
        let dir = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            let names = files
                .filter { ["aiff", "caf", "wav", "mp3", "m4a"].contains($0.pathExtension.lowercased()) }
                .map { $0.deletingPathExtension().lastPathComponent }
                .sorted()
            if !names.isEmpty {
                return names
            }
        }
        return ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
    }()

    func playNotificationSound(
        mode: ToppingSoundMode,
        systemName: String,
        customPath: String,
        volume: Double
    ) {
        activeAlertSound?.stop()
        activeAlertSound = nil

        guard mode != .silent else { return }

        let clampedVolume = Float(max(0.05, min(1.0, volume)))
        var sound: NSSound?

        switch mode {
        case .silent:
            return
        case .customFile:
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) {
                sound = NSSound(contentsOf: URL(fileURLWithPath: trimmed), byReference: true)
            }
            if sound == nil {
                sound = NSSound(named: NSSound.Name(systemName.isEmpty ? "Pop" : systemName))
                    ?? NSSound(named: NSSound.Name("Pop"))
            }
        case .system:
            let chosen = systemName.isEmpty ? "Pop" : systemName
            sound = NSSound(named: NSSound.Name(chosen))
            if sound == nil {
                let sysURL = URL(fileURLWithPath: "/System/Library/Sounds/\(chosen).aiff")
                if FileManager.default.fileExists(atPath: sysURL.path) {
                    sound = NSSound(contentsOf: sysURL, byReference: true)
                }
            }
        }

        if let sound {
            sound.volume = clampedVolume
            activeAlertSound = sound
            sound.play()
        }
    }

    var primarySocketURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("DouhuaBar", isDirectory: true)
            .appendingPathComponent("douhua.sock", isDirectory: false)
    }

    var socketURL: URL {
        let maxSunPath = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        let primary = primarySocketURL
        if primary.path.utf8CString.count <= maxSunPath {
            return primary
        }
        return URL(fileURLWithPath: "/tmp/douhuabar-\(getuid())", isDirectory: true)
            .appendingPathComponent("douhua.sock", isDirectory: false)
    }

    func syncEnabledToppings(_ enabled: Set<ToppingIdentifier>) {
        guard lastSyncedToppings != enabled else { return }
        lastSyncedToppings = enabled
        if !enabled.contains(.fileDropBowl) {
            stagedFiles.removeAll()
        }

        if enabled.contains(.aiAgentHub) {
            isAIAgentHubEnabled = true
            startSocketServerIfNeeded()
            startDevPortMonitorIfNeeded()
            refreshDevPorts(force: false)
        } else {
            stopAIAgentHub()
        }
    }

    func stopAll() {
        lastSyncedToppings = nil
        stagedFiles.removeAll()
        stopAIAgentHub()
    }

    func stageFileURLs(_ urls: [URL]) {
        var added = 0
        for url in urls where !stagedFiles.contains(url) {
            stagedFiles.append(url)
            added += 1
        }
        if added > 0 {
            let l10n = currentL10n
            let msg = added == 1
                ? l10n.fileStagedSingle(urls.first?.lastPathComponent ?? "file")
                : l10n.fileStagedCount(added)
            onLiveNotificationArrived?(AgentStatusEntry(
                id: "file.\(Int(Date().timeIntervalSince1970))",
                source: l10n.fileDropBowlSource,
                state: "info",
                title: msg,
                focusBundle: ""
            ))
        }
    }

    func removeStagedFile(_ url: URL) {
        stagedFiles.removeAll { $0 == url }
    }

    private static func sanitizeField(_ raw: String, maxLength: Int) -> String {
        let cleanedScalars = raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v >= 0x20 && v != 0x7F
        }
        let cleaned = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(maxLength))
    }

    private let maxPushedAgentEntries = 50

    func upsertAgentStatus(
        _ entry: AgentStatusEntry,
        notifyUser: Bool = true,
        allowExternalFocusBundle: Bool = true
    ) {
        let safeID = Self.sanitizeField(entry.id, maxLength: 96)
        let safeSource = Self.sanitizeField(entry.source, maxLength: 48)
        let safeState = Self.sanitizeField(entry.state, maxLength: 24)
        let safeTitle = Self.sanitizeField(entry.title, maxLength: 160)
        guard !safeID.isEmpty, !safeTitle.isEmpty else { return }
        let safeFocus = allowExternalFocusBundle ? Self.sanitizeField(entry.focusBundle, maxLength: 128) : ""
        let sanitized = AgentStatusEntry(
            id: safeID,
            source: safeSource.isEmpty ? "Agent" : safeSource,
            state: safeState.isEmpty ? "info" : safeState,
            title: safeTitle,
            focusBundle: safeFocus,
            updatedAt: entry.updatedAt
        )
        if let idx = pushedAgentEntries.firstIndex(where: { $0.id == sanitized.id }) {
            pushedAgentEntries[idx] = sanitized
        } else {
            pushedAgentEntries.insert(sanitized, at: 0)
            if pushedAgentEntries.count > maxPushedAgentEntries {
                let overflow = pushedAgentEntries.suffix(from: maxPushedAgentEntries)
                let droppedIDs = Set(overflow.map(\.id))
                pushedAgentEntries.removeLast(overflow.count)
                agentEntries.removeAll { droppedIDs.contains($0.id) }
            }
        }
        if let idx = agentEntries.firstIndex(where: { $0.id == sanitized.id }) {
            agentEntries[idx] = sanitized
        } else {
            agentEntries.insert(sanitized, at: 0)
        }
        if notifyUser {
            onLiveNotificationArrived?(sanitized)
        }
    }

    func sendTestLiveNotification() {
        let entry = AgentStatusEntry(
            id: "test.\(Int(Date().timeIntervalSince1970))",
            source: "Douhua Live",
            state: "approval",
            title: currentL10n.testAgentNoticeTitle,
            focusBundle: ""
        )
        upsertAgentStatus(entry, notifyUser: true)
    }

    func copyCLINotifySnippet() {
        let cliPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/SharedSupport/bin/douhua")
            .path
        let cmd = "\"\(cliPath)\" notify --id task-1 --source \"Claude Code\" --state approval --title \"Build Finished\""
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cmd, forType: .string)
    }

    func dismissAgentStatus(id: String) {
        pushedAgentEntries.removeAll { $0.id == id }
        agentEntries.removeAll { $0.id == id }
        if id.hasPrefix("auto.") || id.hasPrefix("workspace.") {
            dismissedAutoIDs.insert(id)
        }
        onLiveNotificationDismissed?(id)
    }

    func clearAllNotifications() {
        let pushedIDs = Set(pushedAgentEntries.map(\.id))
        pushedAgentEntries.removeAll()
        agentEntries.removeAll { pushedIDs.contains($0.id) }
        onLiveNotificationDismissed?(nil)
    }

    func focusTerminal(bundleID: String) {
        if !bundleID.isEmpty,
           let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            app.activate(options: [.activateAllWindows])
            return
        }
        // Fallback: activate Terminal / iTerm2 / Warp / Ghostty if available
        let termBundles = ["com.mitchellh.ghostty", "dev.warp.Warp-Stable", "com.googlecode.iterm2", "com.apple.Terminal"]
        for bid in termBundles {
            if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bid }) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
    }

    /// Scans genuine localhost dev servers, running AI CLI agents, and long-running builds off the main thread,
    /// firing real live notifications whenever a dev server opens, an AI CLI session starts/finishes, or a build finishes.
    func refreshDevPorts(force: Bool = true) {
        guard isAIAgentHubEnabled, !isScanningPorts else { return }
        if !force && Date().timeIntervalSince(lastPortRefreshDate) < 5.0 {
            return
        }
        isScanningPorts = true
        portScanGeneration &+= 1
        let scanGeneration = portScanGeneration
        lastPortRefreshDate = Date()

        let workspaceAgents = Self.detectWorkspaceAIAgents()
        devPortScanTask?.cancel()
        devPortScanTask = Task.detached(priority: .utility) { [weak self] in
            let systemSnapshot = Self.scanDarwinSystemSnapshot()
            let ports = systemSnapshot.ports
            let cliAgents = systemSnapshot.cliAgents
            let buildProcs = systemSnapshot.buildTasks
            await MainActor.run {
                guard let self else { return }
                if self.portScanGeneration == scanGeneration {
                    self.isScanningPorts = false
                    self.devPortScanTask = nil
                }
                guard !Task.isCancelled,
                      self.isAIAgentHubEnabled,
                      self.portScanGeneration == scanGeneration else {
                    return
                }
                let now = Date()
                let l10n = self.currentL10n

                let currentPortsByNum = Dictionary(uniqueKeysWithValues: ports.map { ($0.port, $0) })
                let currentCLIByID = Dictionary(uniqueKeysWithValues: cliAgents.map { ($0.id, $0) })

                if self.hasCompletedInitialPortBaseline {
                    // 1. Newly started localhost dev server ports -> live notification + persistent dismissible card!
                    for portInfo in ports where self.knownDevPorts[portInfo.port] == nil {
                        let notice = AgentStatusEntry(
                            id: "port.open.\(String(portInfo.port))",
                            source: "Dev Server",
                            state: "done",
                            title: l10n.devServerStartedTitle(portInfo.port, portInfo.processName),
                            focusBundle: ""
                        )
                        self.upsertAgentStatus(notice, notifyUser: true)
                    }
                    // Clear stale "port opened" notices when that dev server stops.
                    for oldPort in self.knownDevPorts.keys where currentPortsByNum[oldPort] == nil {
                        self.dismissAgentStatus(id: "port.open.\(String(oldPort))")
                    }

                    // 2. AI CLI Agent start & completion transitions (Claude Code / Codex / Aider / OpenCode / Ollama).
                    for agent in cliAgents where self.knownCLIAgents[agent.id] == nil {
                        self.dismissedAutoIDs.remove(agent.id)
                        let startNotice = AgentStatusEntry(
                            id: "agent.start.\(agent.id)",
                            source: agent.source,
                            state: "running",
                            title: l10n.cliAgentSessionStartedTitle(agent.source),
                            focusBundle: agent.focusBundle
                        )
                        self.upsertAgentStatus(startNotice, notifyUser: true)
                    }
                    for (oldID, oldAgent) in self.knownCLIAgents where currentCLIByID[oldID] == nil {
                        // Skip daemon exits for Antigravity workspace helper itself; notify for real CLI task sessions.
                        guard oldID != "auto.agy" else { continue }
                        self.dismissAgentStatus(id: "agent.start.\(oldID)")
                        let doneNotice = AgentStatusEntry(
                            id: "agent.done.\(oldID).\(Int(now.timeIntervalSince1970))",
                            source: oldAgent.source,
                            state: "approval",
                            title: l10n.cliAgentSessionFinishedTitle(oldAgent.source),
                            focusBundle: oldAgent.focusBundle
                        )
                        self.upsertAgentStatus(doneNotice, notifyUser: true)
                    }

                    // 3. Long-running local build / test commands (>= 8s) using real kernel start timestamps.
                    self.reconcileTrackedBuildTasks(latestBuildProcs: buildProcs, now: now)
                } else {
                    self.hasCompletedInitialPortBaseline = true
                    for (pid, procInfo) in buildProcs {
                        self.activeLongBuildTasks[pid] = (procInfo.label, procInfo.startedAt, procInfo.startTvSec)
                    }
                    self.reconcileBuildWatchTimer()
                }

                self.knownDevPorts = currentPortsByNum
                self.knownCLIAgents = currentCLIByID

                if self.devPorts != ports {
                    self.devPorts = ports
                }
                var merged = self.pushedAgentEntries
                let previousByID = Dictionary(
                    self.agentEntries.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                for var detected in (cliAgents + workspaceAgents) {
                    if self.dismissedAutoIDs.contains(detected.id) { continue }
                    if !merged.contains(where: { $0.id == detected.id }) {
                        if let prev = previousByID[detected.id],
                           prev.source == detected.source,
                           prev.state == detected.state,
                           prev.title == detected.title,
                           prev.focusBundle == detected.focusBundle {
                            detected.updatedAt = prev.updatedAt
                        }
                        merged.append(detected)
                    }
                }
                if self.agentEntries != merged {
                    self.agentEntries = merged
                }
            }
        }
    }

    private func reconcileTrackedBuildTasks(
        latestBuildProcs: [Int32: (label: String, startedAt: Date, startTvSec: UInt64)],
        now: Date
    ) {
        let l10n = currentL10n
        for (pid, info) in Array(activeLongBuildTasks) {
            let stillSameProcess: Bool
            if let live = latestBuildProcs[pid], live.startTvSec == info.startTvSec {
                stillSameProcess = true
            } else {
                stillSameProcess = false
            }
            if !stillSameProcess {
                let elapsed = Int(now.timeIntervalSince(info.startedAt))
                if elapsed >= 8 && elapsed <= 14_400 {
                    let buildNotice = AgentStatusEntry(
                        id: "build.done.\(String(pid))",
                        source: info.label,
                        state: "done",
                        title: l10n.buildTaskFinishedTitle(info.label, elapsed),
                        focusBundle: ""
                    )
                    upsertAgentStatus(buildNotice, notifyUser: true)
                }
                activeLongBuildTasks.removeValue(forKey: pid)
            }
        }
        for (pid, procInfo) in latestBuildProcs where activeLongBuildTasks[pid] == nil {
            activeLongBuildTasks[pid] = (procInfo.label, procInfo.startedAt, procInfo.startTvSec)
        }
        reconcileBuildWatchTimer()
    }

    private func reconcileBuildWatchTimer() {
        guard isAIAgentHubEnabled, !activeLongBuildTasks.isEmpty else {
            buildWatchTimer?.invalidate()
            buildWatchTimer = nil
            return
        }
        guard buildWatchTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkTrackedBuildPIDs()
            }
        }
        timer.tolerance = 0.5
        buildWatchTimer = timer
    }

    private func checkTrackedBuildPIDs() {
        guard isAIAgentHubEnabled, !activeLongBuildTasks.isEmpty else {
            reconcileBuildWatchTimer()
            return
        }
        let now = Date()
        let l10n = currentL10n
        for (pid, info) in Array(activeLongBuildTasks) {
            let currentStart = Self.processKernelStartTime(pid: pid)
            let isSameRunningProcess = (currentStart?.startTvSec == info.startTvSec)
            if !isSameRunningProcess {
                let elapsed = Int(now.timeIntervalSince(info.startedAt))
                // Short-lived CLI calls (e.g. `cargo --version`) finish well under 8s and are silently ignored.
                if elapsed >= 8 && elapsed <= 14_400 {
                    let buildNotice = AgentStatusEntry(
                        id: "build.done.\(String(pid))",
                        source: info.label,
                        state: "done",
                        title: l10n.buildTaskFinishedTitle(info.label, elapsed),
                        focusBundle: ""
                    )
                    upsertAgentStatus(buildNotice, notifyUser: true)
                }
                activeLongBuildTasks.removeValue(forKey: pid)
            }
        }
        reconcileBuildWatchTimer()
    }

    nonisolated private static func processKernelStartTime(pid: Int32) -> (startedAt: Date, startTvSec: UInt64)? {
        var bsd = proc_bsdinfo()
        let expectedSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, expectedSize)
        guard ret == expectedSize, bsd.pbi_start_tvsec > 0 else { return nil }
        let ts = TimeInterval(bsd.pbi_start_tvsec) + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000.0
        return (Date(timeIntervalSince1970: ts), bsd.pbi_start_tvsec)
    }

    nonisolated static func isSafeHTTPBrowserPort(port: Int, processName: String) -> Bool {
        let nonHTTPPorts: Set<Int> = [
            3306, 5432, 5672, 6379, 6380, 9042, 11211, 27017, 27018
        ]
        if nonHTTPPorts.contains(port) {
            return false
        }
        let cleaned = processName
            .replacingOccurrences(of: "\\x20", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let nonHTTPProcesses = [
            "redis", "valkey", "postgres", "postmaste", "mysqld", "mariadbd", "mongod", "memcached"
        ]
        for token in nonHTTPProcesses where cleaned.hasPrefix(token) {
            return false
        }
        return true
    }

    func openPortInBrowser(_ port: Int, processName: String = "") {
        guard Self.isSafeHTTPBrowserPort(port: port, processName: processName),
              let url = URL(string: "http://127.0.0.1:\(String(port))") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func confirmAndReleasePort(_ portInfo: DevPortInfo, l10n: L10n) {
        let pid = portInfo.pid
        let port = portInfo.port
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.confirmReleasePortTitle(port, portInfo.processName, pid)
        alert.addButton(withTitle: l10n.confirmActionBtn)
        alert.addButton(withTitle: l10n.cancelBtn)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task.detached(priority: .userInitiated) { [weak self] in
            guard Self.verifyPIDIsListeningOnPort(pid: pid, port: port) else {
                await MainActor.run {
                    self?.refreshDevPorts(force: true)
                }
                return
            }
            await MainActor.run {
                guard let self else { return }
                if let app = NSRunningApplication(processIdentifier: pid) {
                    app.terminate()
                } else {
                    Darwin.kill(pid, SIGTERM)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.refreshDevPorts(force: true)
                }
            }
        }
    }

    nonisolated private static func listeningTCPPorts(for pid: Int32) -> [Int] {
        let fdBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard fdBytes > 0 else { return [] }
        let strideSize = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(fdBytes) / strideSize + 8)
        let actualBytes = fds.withUnsafeMutableBytes { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_pidinfo(pid, PROC_PIDLISTFDS, 0, base, Int32(buf.count))
        }
        guard actualBytes > 0 else { return [] }
        let fdCount = min(fds.count, Int(actualBytes) / strideSize)
        var ports: [Int] = []
        let expectedSocketSize = Int32(MemoryLayout<socket_fdinfo>.stride)
        for j in 0..<fdCount where fds[j].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var sinfo = socket_fdinfo()
            let ret = proc_pidfdinfo(pid, fds[j].proc_fd, PROC_PIDFDSOCKETINFO, &sinfo, expectedSocketSize)
            guard ret == expectedSocketSize,
                  sinfo.psi.soi_kind == SOCKINFO_TCP,
                  sinfo.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else {
                continue
            }
            let rawPort = sinfo.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport
            let port = Int(UInt16(truncatingIfNeeded: rawPort).bigEndian)
            if port > 0 {
                ports.append(port)
            }
        }
        return ports
    }

    nonisolated private static func verifyPIDIsListeningOnPort(pid: Int32, port: Int) -> Bool {
        guard pid > 0, port > 0 else { return false }
        return listeningTCPPorts(for: pid).contains(port)
    }

    private nonisolated static let devPortExcludedSubstrings: [String] = [
        "controlce", "rapportd", "sharingd", "airplay", "wechat", "weixin",
        "telegram", "discord", "slack", "feishu", "lark", "dingtalk", "logioption",
        "logimgr", "logiplugi", "spotify", "netease", "clash", "mihomo",
        "sing-box", "surge", "v2ray", "xray", "dropbox", "onedrive", "adobe",
        "creative", "figma", "cleanmymac", "lemon", "istat", "bartender", "douhuabar",
        "raycast", "alfred", "1password", "bitwarden", "safari", "webkit",
        "chrome", "firefox", "antigravit", "cursor helper",
        "code helper", "windowserv", "systemuise", "loginwindo", "apsd", "identityse"
    ]

    private nonisolated static let devPortExcludedShortTokens: [String] = [
        "qq", "agy", "music", "gemini"
    ]

    nonisolated private static func isExcludedFromDevPortScan(_ lowerProcessName: String) -> Bool {
        for token in devPortExcludedShortTokens {
            if lowerProcessName == token
                || lowerProcessName.hasPrefix("\(token) ")
                || lowerProcessName.hasPrefix("\(token)helper")
                || lowerProcessName.hasPrefix("\(token).") {
                return true
            }
        }
        for banned in devPortExcludedSubstrings where lowerProcessName.contains(banned) {
            return true
        }
        return false
    }

    nonisolated static func isGenuineDevServerPort(port: Int, processName: String) -> Bool {
        guard port >= 1024, port <= 49151 else { return false }
        let cleaned = processName
            .replacingOccurrences(of: "\\x20", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return false }

        // Exclude chat clients, desktop utilities, Apple AirPlay/Continuity daemons, and peripheral drivers.
        guard !isExcludedFromDevPortScan(cleaned) else {
            return false
        }

        // Known developer runtimes, web servers, databases, containers & local LLM servers.
        let devRuntimeTokens = [
            "node", "bun", "deno", "vite", "esbuild", "next", "nuxt", "astro",
            "webpack", "turbopack", "python", "uvicorn", "gunicorn", "hypercorn",
            "celery", "ruby", "puma", "rails", "jekyll", "go", "air", "dlv",
            "java", "gradle", "kotlin", "dotnet", "php", "artisan", "caddy",
            "nginx", "httpd", "apache", "cargo", "rustc", "trunk", "swift",
            "vapor", "hugo", "docker", "com.docke", "vpnkit", "orbstack",
            "postgres", "postmaste", "mysqld", "mariadbd", "redis", "valkey",
            "mongod", "minio", "ollama", "llama", "vllm", "lmstudio",
            "jupyter", "ipython", "streamlit", "gradio", "storybook"
        ]
        for token in devRuntimeTokens where cleaned == token || (token.count >= 4 && cleaned.hasPrefix(token)) {
            return true
        }

        // Common localhost development ports when not owned by a desktop chat/system app.
        let standardDevPorts: Set<Int> = [
            3000, 3001, 3002, 3003, 3333, 4000, 4173, 4200, 4321,
            5173, 5174, 5175, 5432, 5500, 6006, 6379,
            8000, 8001, 8080, 8081, 8088, 8443, 8501, 8888, 9000, 11434
        ]
        return standardDevPorts.contains(port)
    }

    private static func detectWorkspaceAIAgents() -> [AgentStatusEntry] {
        var entries: [AgentStatusEntry] = []
        var seenLabels = Set<String>()

        for app in RunningAppCache.shared.entriesByPID.values where app.activationPolicy == .regular {
            let bid = (app.bundleIdentifier ?? "").lowercased()
            let name = (app.localizedName ?? "").lowercased()
            let matchedLabel: String?
            if bid.hasPrefix("com.google.antigravity") || name == "antigravity" {
                matchedLabel = "Antigravity"
            } else if bid == "com.todesktop.230313mzl4w4u92" || bid.hasPrefix("com.cursor.") || name == "cursor" {
                matchedLabel = "Cursor"
            } else if bid.hasPrefix("com.exafunction.windsurf") || bid.hasPrefix("com.codeium.windsurf") || name == "windsurf" {
                matchedLabel = "Windsurf"
            } else if bid == "com.anthropic.claudefordesktop" {
                matchedLabel = "Claude Desktop"
            } else if bid == "com.openai.chat" {
                matchedLabel = "ChatGPT"
            } else {
                matchedLabel = nil
            }
            guard let label = matchedLabel, seenLabels.insert(label).inserted else { continue }
            entries.append(
                AgentStatusEntry(
                    id: "workspace.\(label.lowercased())",
                    source: label,
                    state: "running",
                    title: "IDE / Desktop Agent (PID \(String(app.pid)))",
                    focusBundle: app.bundleIdentifier ?? ""
                )
            )
        }
        return entries
    }

    nonisolated private static func asciiLowercaseEqual(_ slice: ArraySlice<CChar>, to expected: StaticString) -> Bool {
        let count = slice.count
        guard count == expected.utf8CodeUnitCount else { return false }
        return expected.withUTF8Buffer { exp in
            var idx = slice.startIndex
            for i in 0..<count {
                var b = UInt8(bitPattern: slice[idx])
                if b >= 0x41 && b <= 0x5A { b &+= 0x20 }
                if b != exp[i] { return false }
                idx += 1
            }
            return true
        }
    }

    nonisolated private static func scanDarwinSystemSnapshot() -> (
        ports: [DevPortInfo],
        cliAgents: [AgentStatusEntry],
        buildTasks: [Int32: (label: String, startedAt: Date, startTvSec: UInt64)]
    ) {
        let currentUID = getuid()
        let estBytes = proc_listpids(UInt32(PROC_UID_ONLY), currentUID, nil, 0)
        guard estBytes > 0 else { return ([], [], [:]) }

        var pids = [pid_t](repeating: 0, count: Int(estBytes) / MemoryLayout<pid_t>.stride + 64)
        let bytes = pids.withUnsafeMutableBytes { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_listpids(UInt32(PROC_UID_ONLY), currentUID, base, Int32(buf.count))
        }
        guard bytes > 0 else { return ([], [], [:]) }
        let actualCount = min(pids.count, Int(bytes) / MemoryLayout<pid_t>.stride)
        let sortedPIDs = pids[0..<actualCount].filter { $0 > 0 }.sorted()

        let knownCLIAgents: [(binary: StaticString, key: String, label: String, detail: String, perPID: Bool)] = [
            ("agy", "agy", "Antigravity Agent", "AI Workspace Engine Active", false),
            ("claude", "claude", "Claude Code", "CLI Session Active", true),
            ("codex", "codex", "Codex CLI", "CLI Session Active", true),
            ("gemini", "gemini", "Gemini CLI", "CLI Session Active", true),
            ("aider", "aider", "Aider", "AI Pair Programming", true),
            ("opencode", "opencode", "OpenCode", "Terminal Agent Active", true),
            ("ollama", "ollama", "Ollama", "Local LLM Daemon Online", false),
            ("llama-server", "llama-server", "llama.cpp", "Local Inference Server", false)
        ]

        let trackedBuildBinaries: [(binary: StaticString, label: String)] = [
            ("swift-build", "Swift Build"),
            ("swift-test", "Swift Test"),
            ("xcodebuild", "Xcode Build"),
            ("cargo", "Cargo"),
            ("gradle", "Gradle"),
            ("pytest", "Pytest"),
            ("tsc", "TypeScript"),
            ("webpack", "Webpack")
        ]

        var foundAgents: [AgentStatusEntry] = []
        var foundPorts: [DevPortInfo] = []
        var seenPorts = Set<Int>()
        var seenDaemonKeys = Set<String>()
        var buildTasks: [Int32: (label: String, startedAt: Date, startTvSec: UInt64)] = [:]
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for pid in sortedPIDs {
            let len = Int(proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)))
            guard len > 0 else { continue }
            var nameStart = 0
            var scanIdx = len - 1
            while scanIdx >= 0 {
                if pathBuffer[scanIdx] == 0x2F { // '/'
                    nameStart = scanIdx + 1
                    break
                }
                scanIdx -= 1
            }
            let baseSlice = pathBuffer[nameStart..<len]
            guard !baseSlice.isEmpty else { continue }

            for spec in knownCLIAgents where asciiLowercaseEqual(baseSlice, to: spec.binary) {
                if !spec.perPID && !seenDaemonKeys.insert(spec.key).inserted {
                    break
                }
                let entryID = spec.perPID ? "auto.\(spec.key).\(String(pid))" : "auto.\(spec.key)"
                foundAgents.append(
                    AgentStatusEntry(
                        id: entryID,
                        source: spec.label,
                        state: "running",
                        title: "\(spec.detail) (PID \(String(pid)))",
                        focusBundle: ""
                    )
                )
                break
            }

            for spec in trackedBuildBinaries where asciiLowercaseEqual(baseSlice, to: spec.binary) {
                if let startInfo = processKernelStartTime(pid: pid) {
                    buildTasks[pid] = (spec.label, startInfo.startedAt, startInfo.startTvSec)
                }
                break
            }

            let procName = String(decoding: baseSlice.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let cleanedProcLower = procName
                .replacingOccurrences(of: "\\x20", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !cleanedProcLower.isEmpty, !isExcludedFromDevPortScan(cleanedProcLower) else {
                continue
            }
            let listenPorts = listeningTCPPorts(for: pid)
            guard !listenPorts.isEmpty else { continue }
            for port in listenPorts where !seenPorts.contains(port) && isGenuineDevServerPort(port: port, processName: procName) {
                seenPorts.insert(port)
                foundPorts.append(DevPortInfo(port: port, pid: pid, processName: procName))
            }
        }
        return (foundPorts.sorted { $0.port < $1.port }, foundAgents, buildTasks)
    }

    enum SocketCommand: Equatable, Sendable {
        case upsert(AgentStatusEntry)
        case dismiss(String)
    }

    private func startSocketServerIfNeeded() {
        guard socketReadSource == nil else { return }
        let targetURL = socketURL
        let dirURL = targetURL.deletingLastPathComponent()
        let dirPath = dirURL.path
        let sockPath = targetURL.path

        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var dirStat = stat()
        guard Darwin.lstat(dirPath, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == getuid() else {
            return
        }
        _ = Darwin.chmod(dirPath, 0o700)
        Darwin.unlink(sockPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let utf8 = sockPath.utf8CString
        guard utf8.count <= maxLen else {
            Darwin.close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (i, ch) in utf8.enumerated() {
                    dst[i] = ch
                }
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            Darwin.close(fd)
            return
        }
        _ = Darwin.chmod(sockPath, 0o600)
        guard Darwin.listen(fd, 8) == 0 else {
            Darwin.unlink(sockPath)
            Darwin.close(fd)
            return
        }
        _ = Darwin.fcntl(fd, F_SETFL, O_NONBLOCK)
        socketFD = fd
        activeSocketPath = sockPath

        let listenFD = fd
        let clientQueue = socketClientQueue
        let clientSem = socketClientSemaphore
        let src = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: socketQueue)
        src.setEventHandler { [weak self] in
            while true {
                let clientFD = Darwin.accept(listenFD, nil, nil)
                if clientFD < 0 { break }
                guard clientSem.wait(timeout: .now()) == .success else {
                    Darwin.close(clientFD)
                    continue
                }
                clientQueue.async { [weak self] in
                    defer {
                        Darwin.close(clientFD)
                        clientSem.signal()
                    }
                    guard let command = Self.readSocketCommand(clientFD: clientFD) else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.isAIAgentHubEnabled else { return }
                        switch command {
                        case .upsert(let entry):
                            self.upsertAgentStatus(entry, notifyUser: true, allowExternalFocusBundle: true)
                        case .dismiss(let id):
                            self.dismissAgentStatus(id: id)
                        }
                    }
                }
            }
        }
        src.setCancelHandler {
            Darwin.close(listenFD)
        }
        src.resume()
        socketReadSource = src
    }

    nonisolated static func decodeSocketPayload(_ payload: Data) -> SocketCommand? {
        guard !payload.isEmpty else { return nil }
        let candidateData: Data
        if let newlineIdx = payload.firstIndex(of: 0x0A) {
            let firstLine = payload[..<newlineIdx]
            candidateData = firstLine.isEmpty ? payload : Data(firstLine)
        } else {
            candidateData = payload
        }
        struct DismissProbe: Decodable {
            let dismiss: String?
        }
        if let dismissID = (try? JSONDecoder().decode(DismissProbe.self, from: candidateData))?.dismiss,
           !dismissID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .dismiss(dismissID)
        }
        guard let entry = try? JSONDecoder().decode(AgentStatusEntry.self, from: candidateData) else {
            return nil
        }
        return .upsert(entry)
    }

    private nonisolated static func readSocketCommand(clientFD: Int32) -> SocketCommand? {
        let flags = Darwin.fcntl(clientFD, F_GETFL)
        if flags >= 0 {
            _ = Darwin.fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK)
        }

        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        _ = withUnsafePointer(to: &timeout) { ptr in
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var payload = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let deadlineNs = DispatchTime.now().uptimeNanoseconds + 1_000_000_000
        while payload.count < 65_536 {
            guard DispatchTime.now().uptimeNanoseconds < deadlineNs else { break }
            let n = Darwin.read(clientFD, &buf, buf.count)
            if n == 0 { break }
            if n < 0 {
                let err = Darwin.errno
                if err == EINTR { continue }
                if (err == EAGAIN || err == EWOULDBLOCK) && !payload.isEmpty { break }
                return nil
            }
            payload.append(contentsOf: buf[0..<n])
            if buf[0..<n].contains(0x0A), let cmd = decodeSocketPayload(payload) {
                return cmd
            }
        }
        return decodeSocketPayload(payload)
    }

    private func startDevPortMonitorIfNeeded() {
        guard devPortMonitorTimer == nil else { return }
        rescheduleDevPortMonitorTimer()
    }

    private var isPausedForInactiveSession: Bool = false

    func setSessionInactive(_ inactive: Bool) {
        guard isPausedForInactiveSession != inactive else { return }
        isPausedForInactiveSession = inactive
        if inactive {
            devPortMonitorTimer?.invalidate()
            devPortMonitorTimer = nil
        } else {
            rescheduleDevPortMonitorTimer()
            if isAIAgentHubEnabled {
                refreshDevPorts(force: false)
            }
        }
    }

    private func rescheduleDevPortMonitorTimer() {
        devPortMonitorTimer?.invalidate()
        devPortMonitorTimer = nil
        guard isAIAgentHubEnabled, !isPausedForInactiveSession else { return }
        let interval: TimeInterval = toppingsUIVisibleSources.isEmpty ? 75.0 : 20.0
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDevPorts(force: false)
            }
        }
        timer.tolerance = interval * 0.25
        devPortMonitorTimer = timer
    }

    private func stopAIAgentHub() {
        isAIAgentHubEnabled = false
        portScanGeneration &+= 1
        devPortScanTask?.cancel()
        devPortScanTask = nil
        isScanningPorts = false
        devPortMonitorTimer?.invalidate()
        devPortMonitorTimer = nil
        buildWatchTimer?.invalidate()
        buildWatchTimer = nil
        if let src = socketReadSource {
            socketReadSource = nil
            socketFD = -1
            src.cancel()
        } else if socketFD >= 0 {
            Darwin.close(socketFD)
            socketFD = -1
        }
        if let activeSocketPath {
            Darwin.unlink(activeSocketPath)
            self.activeSocketPath = nil
        }
        try? FileManager.default.removeItem(at: primarySocketURL)
        try? FileManager.default.removeItem(at: socketURL)
        hasCompletedInitialPortBaseline = false
        knownDevPorts.removeAll()
        knownCLIAgents.removeAll()
        dismissedAutoIDs.removeAll()
        activeLongBuildTasks.removeAll()
        pushedAgentEntries.removeAll()
        agentEntries.removeAll()
        devPorts.removeAll()
    }
}
