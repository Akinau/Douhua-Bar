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

    private var pushedAgentEntries: [AgentStatusEntry] = []
    private var knownDevPorts: [Int: DevPortInfo] = [:]
    private var knownCLIAgents: [String: AgentStatusEntry] = [:]
    private var dismissedAutoIDs: Set<String> = []
    private var activeLongBuildTasks: [Int32: (label: String, startedAt: Date)] = [:]
    private var hasCompletedInitialPortBaseline = false
    private var isAIAgentHubEnabled = false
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
    private var socketReadSource: DispatchSourceRead?
    private let socketQueue = DispatchQueue(label: "com.douhuabar.toppings.socket", qos: .utility)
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

    var socketURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("DouhuaBar", isDirectory: true)
            .appendingPathComponent("douhua.sock", isDirectory: false)
    }

    func syncEnabledToppings(_ enabled: Set<ToppingIdentifier>) {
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
            onLiveNotificationArrived?(AgentStatusEntry(
                id: "file.\(Int(Date().timeIntervalSince1970))",
                source: "暂存豆花碗",
                state: "info",
                title: added == 1 ? "已暂存 \(urls.first?.lastPathComponent ?? "文件")" : "已暂存 \(added) 个文件",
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
            title: "AI Agent 任务完成 · 等待确认",
            focusBundle: ""
        )
        upsertAgentStatus(entry, notifyUser: true)
    }

    func copyCLINotifySnippet() {
        let cmd = """
        open "douhuabar://notify?id=task-1&source=Claude%20Code&state=approval&title=Build%20Finished"
        """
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
    }

    func clearAllNotifications() {
        let pushedIDs = Set(pushedAgentEntries.map(\.id))
        pushedAgentEntries.removeAll()
        agentEntries.removeAll { pushedIDs.contains($0.id) }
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
            let ports = Self.scanListeningPortsSync()
            let processScan = Self.scanDarwinProcessesForAgentsAndBuilds()
            let cliAgents = processScan.cliAgents
            let buildProcs = processScan.buildTasks
            await MainActor.run {
                guard let self else { return }
                guard !Task.isCancelled,
                      self.isAIAgentHubEnabled,
                      self.portScanGeneration == scanGeneration else {
                    return
                }
                self.isScanningPorts = false
                self.devPortScanTask = nil
                let now = Date()

                let currentPortsByNum = Dictionary(uniqueKeysWithValues: ports.map { ($0.port, $0) })
                let currentCLIByID = Dictionary(uniqueKeysWithValues: cliAgents.map { ($0.id, $0) })

                if self.hasCompletedInitialPortBaseline {
                    // 1. Newly started localhost dev server ports -> live notification + persistent dismissible card!
                    for portInfo in ports where self.knownDevPorts[portInfo.port] == nil {
                        let notice = AgentStatusEntry(
                            id: "port.open.\(String(portInfo.port))",
                            source: "Dev Server",
                            state: "done",
                            title: ":\(String(portInfo.port)) \(portInfo.processName) 已启动",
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
                            title: "\(agent.source) 会话已启动",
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
                            title: "\(oldAgent.source) 任务已结束 · 请查看终端",
                            focusBundle: oldAgent.focusBundle
                        )
                        self.upsertAgentStatus(doneNotice, notifyUser: true)
                    }

                    // 3. Long-running local build / test commands (>= 8s) finishing -> notify user automatically!
                    let currentBuildPIDs = Set(buildProcs.keys)
                    for (pid, info) in self.activeLongBuildTasks where !currentBuildPIDs.contains(pid) {
                        let elapsed = Int(now.timeIntervalSince(info.startedAt))
                        if elapsed >= 8 {
                            let buildNotice = AgentStatusEntry(
                                id: "build.done.\(String(pid))",
                                source: info.label,
                                state: "done",
                                title: "\(info.label) 构建/任务已完成 (\(String(elapsed))s)",
                                focusBundle: ""
                            )
                            self.upsertAgentStatus(buildNotice, notifyUser: true)
                        }
                        self.activeLongBuildTasks.removeValue(forKey: pid)
                    }
                    for (pid, label) in buildProcs where self.activeLongBuildTasks[pid] == nil {
                        self.activeLongBuildTasks[pid] = (label, now)
                    }
                } else {
                    self.hasCompletedInitialPortBaseline = true
                    for (pid, label) in buildProcs {
                        self.activeLongBuildTasks[pid] = (label, now)
                    }
                }

                self.knownDevPorts = currentPortsByNum
                self.knownCLIAgents = currentCLIByID

                if self.devPorts != ports {
                    self.devPorts = ports
                }
                var merged = self.pushedAgentEntries
                for detected in (cliAgents + workspaceAgents) {
                    if self.dismissedAutoIDs.contains(detected.id) { continue }
                    if !merged.contains(where: { $0.id == detected.id }) {
                        merged.append(detected)
                    }
                }
                if self.agentEntries != merged {
                    self.agentEntries = merged
                }
            }
        }
    }

    func openPortInBrowser(_ port: Int) {
        if let url = URL(string: "http://127.0.0.1:\(String(port))") {
            NSWorkspace.shared.open(url)
        }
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

    nonisolated private static func verifyPIDIsListeningOnPort(pid: Int32, port: Int) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP:\(String(port))", "-sTCP:LISTEN", "-F", "pn"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8) else {
                return false
            }
            var sawPID = false
            var sawPort = false
            let expectedPIDLine = "p\(pid)"
            let expectedPortSuffix = ":\(port)"
            for line in text.split(separator: "\n") {
                if line == expectedPIDLine {
                    sawPID = true
                } else if line.hasPrefix("n") && line.hasSuffix(expectedPortSuffix) {
                    sawPort = true
                }
            }
            return sawPID && sawPort
        } catch {
            return false
        }
    }

    nonisolated static func isGenuineDevServerPort(port: Int, processName: String) -> Bool {
        guard port >= 1024, port <= 49151 else { return false }
        let cleaned = processName
            .replacingOccurrences(of: "\\x20", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return false }

        // Exclude chat clients, desktop utilities, Apple AirPlay/Continuity daemons, and peripheral drivers.
        let excludedSubstrings = [
            "controlce", "rapportd", "sharingd", "airplay", "qq", "wechat", "weixin",
            "telegram", "discord", "slack", "feishu", "lark", "dingtalk", "logioption",
            "logimgr", "logiplugi", "spotify", "netease", "music", "clash", "mihomo",
            "sing-box", "surge", "v2ray", "xray", "dropbox", "onedrive", "adobe",
            "creative", "figma", "cleanmymac", "lemon", "istat", "bartender", "douhuabar",
            "raycast", "alfred", "1password", "bitwarden", "safari", "webkit",
            "chrome", "firefox", "antigravit", "agy", "gemini", "cursor helper",
            "code helper", "windowserv", "systemuise", "loginwindo", "apsd", "identityse"
        ]
        for banned in excludedSubstrings where cleaned.contains(banned) {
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
        for token in devRuntimeTokens where cleaned.contains(token) {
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

    nonisolated private static func scanListeningPortsSync() -> [DevPortInfo] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        let data: Data
        do {
            try proc.run()
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
        } catch {
            return []
        }

        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var results: [DevPortInfo] = []
        var seen = Set<Int>()
        var currentPID: Int32 = 0
        var currentCmd = "process"

        for line in output.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let val = String(line.dropFirst())
            switch tag {
            case "p":
                currentPID = Int32(val) ?? 0
            case "c":
                currentCmd = val.replacingOccurrences(of: "\\x20", with: " ")
            case "n":
                if let colonIdx = val.lastIndex(of: ":"),
                   let port = Int(val[val.index(after: colonIdx)...]),
                   currentPID > 0,
                   !seen.contains(port),
                   isGenuineDevServerPort(port: port, processName: currentCmd) {
                    seen.insert(port)
                    results.append(DevPortInfo(port: port, pid: currentPID, processName: currentCmd))
                }
            default:
                break
            }
        }
        return results.sorted { $0.port < $1.port }
    }

    private static func detectWorkspaceAIAgents() -> [AgentStatusEntry] {
        let knownApps: [(token: String, label: String)] = [
            ("antigravity", "Antigravity"),
            ("com.todesktop.230313mzl4w4u92", "Cursor"),
            ("cursor", "Cursor"),
            ("windsurf", "Windsurf"),
            ("com.anthropic.claudefordesktop", "Claude Desktop"),
            ("com.openai.chat", "ChatGPT")
        ]

        var entries: [AgentStatusEntry] = []
        var seenLabels = Set<String>()

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let bid = (app.bundleIdentifier ?? "").lowercased()
            let name = (app.localizedName ?? "").lowercased()
            for spec in knownApps where !seenLabels.contains(spec.label) {
                if bid.contains(spec.token) || name == spec.token {
                    seenLabels.insert(spec.label)
                    entries.append(
                        AgentStatusEntry(
                            id: "workspace.\(spec.label.lowercased())",
                            source: spec.label,
                            state: "running",
                            title: "IDE / Desktop Agent (PID \(String(app.processIdentifier)))",
                            focusBundle: app.bundleIdentifier ?? ""
                        )
                    )
                }
            }
        }
        return entries
    }

    nonisolated private static func scanDarwinProcessesForAgentsAndBuilds() -> (cliAgents: [AgentStatusEntry], buildTasks: [Int32: String]) {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return ([], [:]) }

        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let bytes = pids.withUnsafeMutableBytes { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(buf.count))
        }
        guard bytes > 0 else { return ([], [:]) }
        let actualCount = Int(bytes) / MemoryLayout<pid_t>.stride

        let knownCLIAgents: [(binary: String, label: String, detail: String)] = [
            ("agy", "Antigravity Agent", "AI Workspace Engine Active"),
            ("claude", "Claude Code", "CLI Session Active"),
            ("codex", "Codex CLI", "CLI Session Active"),
            ("gemini", "Gemini CLI", "CLI Session Active"),
            ("aider", "Aider", "AI Pair Programming"),
            ("opencode", "OpenCode", "Terminal Agent Active"),
            ("ollama", "Ollama", "Local LLM Daemon Online"),
            ("llama-server", "llama.cpp", "Local Inference Server")
        ]

        let trackedBuildBinaries: [String: String] = [
            "swift-build": "Swift Build",
            "swift-test": "Swift Test",
            "xcodebuild": "Xcode Build",
            "cargo": "Cargo",
            "gradle": "Gradle",
            "pytest": "Pytest",
            "tsc": "TypeScript",
            "webpack": "Webpack"
        ]

        var found: [AgentStatusEntry] = []
        var buildTasks: [Int32: String] = [:]
        var seenSources = Set<String>()
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for i in 0..<min(actualCount, pids.count) {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            guard len > 0 else { continue }
            let rawBytes = pathBuffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }
            let path = String(decoding: rawBytes, as: UTF8.self)
            let baseName = URL(fileURLWithPath: path).lastPathComponent.lowercased()

            for spec in knownCLIAgents where baseName == spec.binary && !seenSources.contains(spec.label) {
                seenSources.insert(spec.label)
                found.append(
                    AgentStatusEntry(
                        id: "auto.\(spec.binary)",
                        source: spec.label,
                        state: "running",
                        title: "\(spec.detail) (PID \(String(pid)))",
                        focusBundle: ""
                    )
                )
            }

            if let buildLabel = trackedBuildBinaries[baseName] {
                buildTasks[pid] = buildLabel
            }
        }
        return (found, buildTasks)
    }

    private func startSocketServerIfNeeded() {
        guard socketReadSource == nil else { return }
        let sockPath = socketURL.path
        try? FileManager.default.createDirectory(at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)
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
        guard bindRes == 0, Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            return
        }
        _ = Darwin.chmod(sockPath, 0o600)
        _ = Darwin.fcntl(fd, F_SETFL, O_NONBLOCK)
        socketFD = fd

        let listenFD = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: socketQueue)
        src.setEventHandler { [weak self] in
            if let entry = Self.acceptSocketConnectionOffMain(listenFD: listenFD) {
                Task { @MainActor [weak self] in
                    guard let self, self.isAIAgentHubEnabled else { return }
                    self.upsertAgentStatus(entry, notifyUser: true, allowExternalFocusBundle: false)
                }
            }
        }
        src.setCancelHandler {
            Darwin.close(listenFD)
        }
        src.resume()
        socketReadSource = src
    }

    private nonisolated static func acceptSocketConnectionOffMain(listenFD: Int32) -> AgentStatusEntry? {
        guard listenFD >= 0 else { return nil }
        let client = Darwin.accept(listenFD, nil, nil)
        guard client >= 0 else { return nil }
        defer { Darwin.close(client) }

        let flags = Darwin.fcntl(client, F_GETFL)
        if flags >= 0 {
            _ = Darwin.fcntl(client, F_SETFL, flags & ~O_NONBLOCK)
        }

        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        _ = withUnsafePointer(to: &timeout) { ptr in
            Darwin.setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var payload = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let deadlineNs = DispatchTime.now().uptimeNanoseconds + 1_000_000_000
        while payload.count < 65_536 {
            guard DispatchTime.now().uptimeNanoseconds < deadlineNs else { return nil }
            let n = Darwin.read(client, &buf, buf.count)
            if n == 0 { break }
            if n < 0 { return nil }
            payload.append(contentsOf: buf[0..<n])
        }
        guard !payload.isEmpty else { return nil }
        return try? JSONDecoder().decode(AgentStatusEntry.self, from: payload)
    }

    private func startDevPortMonitorIfNeeded() {
        guard devPortMonitorTimer == nil else { return }
        rescheduleDevPortMonitorTimer()
    }

    private func rescheduleDevPortMonitorTimer() {
        devPortMonitorTimer?.invalidate()
        devPortMonitorTimer = nil
        guard isAIAgentHubEnabled else { return }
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
        if let src = socketReadSource {
            socketReadSource = nil
            socketFD = -1
            src.cancel()
        } else if socketFD >= 0 {
            Darwin.close(socketFD)
            socketFD = -1
        }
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
