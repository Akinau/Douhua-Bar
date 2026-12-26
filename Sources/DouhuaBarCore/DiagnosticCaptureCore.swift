import Foundation
import os

public enum DiagnosticCategory: String, Codable, CaseIterable, Sendable {
    case lifecycle
    case permissions
    case scan
    case snapshots
    case hiding
    case activation
    case focus
    case reorder
    case export
}

public enum DiagnosticLevel: String, Codable, CaseIterable, Sendable {
    case info
    case warn
    case error
}

public struct DiagnosticTraceEvent: Codable, Equatable, Sendable {
    public let seq: UInt64
    public let timestampISO8601: String
    public let uptimeMs: UInt64
    public let category: DiagnosticCategory
    public let level: DiagnosticLevel
    public let message: String
    public let metadata: [String: String]

    public init(
        seq: UInt64,
        timestampISO8601: String,
        uptimeMs: UInt64,
        category: DiagnosticCategory,
        level: DiagnosticLevel,
        message: String,
        metadata: [String: String] = [:]
    ) {
        self.seq = seq
        self.timestampISO8601 = timestampISO8601
        self.uptimeMs = uptimeMs
        self.category = category
        self.level = level
        self.message = message
        self.metadata = metadata
    }

    public func formattedLine() -> String {
        let base = "[\(timestampISO8601)] [\(level.rawValue.uppercased())] [\(category.rawValue)] (#\(seq)) \(message)"
        guard !metadata.isEmpty else { return base }
        let pairs = metadata.keys.sorted().map { key in
            "\(key)=\(metadata[key] ?? "")"
        }.joined(separator: " ")
        return "\(base) | \(pairs)"
    }
}

public struct DiagnosticCaptureStatus: Equatable, Sendable {
    public let isEnabled: Bool
    public let sessionEventCount: Int
    public let bufferedEventCount: Int
    public let startedAt: Date?
    public let diskBytes: Int64
    public let logsDirectoryURL: URL

    public init(
        isEnabled: Bool,
        sessionEventCount: Int,
        bufferedEventCount: Int,
        startedAt: Date?,
        diskBytes: Int64,
        logsDirectoryURL: URL
    ) {
        self.isEnabled = isEnabled
        self.sessionEventCount = sessionEventCount
        self.bufferedEventCount = bufferedEventCount
        self.startedAt = startedAt
        self.diskBytes = diskBytes
        self.logsDirectoryURL = logsDirectoryURL
    }
}

public enum DiagnosticPrivacyRedactor {
    private static func fnv1a32Hex(_ string: String) -> String {
        var hash: UInt32 = 2166136261
        for byte in string.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16777619
        }
        return String(format: "%08x", hash)
    }

    public static func redactPaths(
        in text: String,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        userName: String = NSUserName()
    ) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        let normalizedHome = homePath.hasSuffix("/") && homePath.count > 1
            ? String(homePath.dropLast())
            : homePath
        if !normalizedHome.isEmpty && normalizedHome != "/" {
            result = result.replacingOccurrences(of: normalizedHome, with: "~")
        }
        if userName.count >= 2 {
            let usersPrefix = "/Users/\(userName)"
            result = result.replacingOccurrences(
                of: usersPrefix,
                with: "~",
                options: [.caseInsensitive]
            )
        }
        return result
    }

    public static func redactMenuText(
        _ text: String,
        includeRaw: Bool = false,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        userName: String = NSUserName()
    ) -> String {
        guard !text.isEmpty else { return text }
        if includeRaw {
            return redactPaths(in: text, homePath: homePath, userName: userName)
        }
        return "<redacted len=\(text.count) hash=\(fnv1a32Hex(text))>"
    }

    public static func redactCanonicalID(
        _ canonicalID: String,
        includeRaw: Bool = false,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        userName: String = NSUserName()
    ) -> String {
        guard !canonicalID.isEmpty else { return canonicalID }
        if includeRaw {
            return redactPaths(in: canonicalID, homePath: homePath, userName: userName)
        }
        guard let range = canonicalID.range(of: "::") else {
            return redactPaths(in: canonicalID, homePath: homePath, userName: userName)
        }
        let bundlePrefix = redactPaths(
            in: String(canonicalID[..<range.lowerBound]),
            homePath: homePath,
            userName: userName
        )
        let suffix = String(canonicalID[range.upperBound...])
        return "\(bundlePrefix)::hash:\(fnv1a32Hex(suffix))"
    }

    public static func redactDictionary(
        _ dict: [String: String],
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        userName: String = NSUserName()
    ) -> [String: String] {
        guard !dict.isEmpty else { return dict }
        var out: [String: String] = [:]
        out.reserveCapacity(dict.count)
        for (key, value) in dict {
            out[key] = redactPaths(in: value, homePath: homePath, userName: userName)
        }
        return out
    }

    public static func sanitizedSettings(
        _ settings: DouhuaBarSettings,
        includeRawMenuTitles: Bool = false,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        userName: String = NSUserName()
    ) -> DouhuaBarSettings {
        var copy = settings
        copy.toppingCustomSoundPath = redactPaths(
            in: copy.toppingCustomSoundPath,
            homePath: homePath,
            userName: userName
        )
        if !includeRawMenuTitles {
            copy.customMainIconText = redactMenuText(
                copy.customMainIconText,
                includeRaw: false,
                homePath: homePath,
                userName: userName
            )
            copy.spacers = copy.spacers.map { spacer in
                var s = spacer
                s.customText = redactMenuText(s.customText, includeRaw: false, homePath: homePath, userName: userName)
                return s
            }
            copy.triggers = copy.triggers.map { trigger in
                var t = trigger
                t.name = redactMenuText(t.name, includeRaw: false, homePath: homePath, userName: userName)
                switch t.condition {
                case .frontmostApp(let bid, let appName):
                    let redactedBid = bid.lowercased().hasPrefix("com.apple.")
                        ? bid
                        : "bundle:hash:\(fnv1a32Hex(bid))"
                    let redactedAppName = redactMenuText(appName, includeRaw: false, homePath: homePath, userName: userName)
                    t.condition = .frontmostApp(bundleIdentifier: redactedBid, appName: redactedAppName)
                case .wifiSSID(let ssid):
                    t.condition = .wifiSSID(ssid: redactMenuText(ssid, includeRaw: false, homePath: homePath, userName: userName))
                default:
                    break
                }
                return t
            }
            copy.profiles = copy.profiles.map { profile in
                var p = profile
                p.name = redactMenuText(p.name, includeRaw: false, homePath: homePath, userName: userName)
                var redactedSections: [String: MenuBarSection] = [:]
                for key in p.itemSections.keys.sorted() {
                    let rKey = redactCanonicalID(key, includeRaw: false, homePath: homePath, userName: userName)
                    if let sec = p.itemSections[key] {
                        redactedSections[rKey] = sec
                    }
                }
                p.itemSections = redactedSections
                p.itemOrder = p.itemOrder.map {
                    redactCanonicalID($0, includeRaw: false, homePath: homePath, userName: userName)
                }
                p.groups = p.groups.map { group in
                    var g = group
                    g.name = redactMenuText(g.name, includeRaw: false, homePath: homePath, userName: userName)
                    g.canonicalIDs = g.canonicalIDs.map {
                        redactCanonicalID($0, includeRaw: false, homePath: homePath, userName: userName)
                    }
                    return g
                }
                return p
            }
            copy.showForUpdates.watchedCanonicalIDs = Set(
                copy.showForUpdates.watchedCanonicalIDs.map {
                    redactCanonicalID($0, includeRaw: false, homePath: homePath, userName: userName)
                }
            )
            var redactedCounts: [String: Int] = [:]
            for key in copy.itemClickCounts.keys.sorted() {
                let rKey = redactCanonicalID(key, includeRaw: false, homePath: homePath, userName: userName)
                redactedCounts[rKey, default: 0] += copy.itemClickCounts[key] ?? 0
            }
            copy.itemClickCounts = redactedCounts
            var redactedHotkeys: [String: ShortcutKeyCombo] = [:]
            for key in copy.perItemHotkeys.keys.sorted() {
                let rKey = redactCanonicalID(key, includeRaw: false, homePath: homePath, userName: userName)
                if let combo = copy.perItemHotkeys[key] {
                    redactedHotkeys[rKey] = combo
                }
            }
            copy.perItemHotkeys = redactedHotkeys
        }
        return copy
    }

    public static func sanitizedTraceEvent(
        _ event: DiagnosticTraceEvent,
        includeRawMenuTitles: Bool = false,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        userName: String = NSUserName()
    ) -> DiagnosticTraceEvent {
        let redactedMessage = redactPaths(in: event.message, homePath: homePath, userName: userName)
        var redactedMeta: [String: String] = [:]
        redactedMeta.reserveCapacity(event.metadata.count)
        for (key, rawValue) in event.metadata {
            let pathClean = redactPaths(in: rawValue, homePath: homePath, userName: userName)
            guard !includeRawMenuTitles else {
                redactedMeta[key] = pathClean
                continue
            }
            let lowerKey = key.lowercased()
            if lowerKey == "canonicalid" {
                redactedMeta[key] = redactCanonicalID(pathClean, includeRaw: false, homePath: homePath, userName: userName)
            } else if lowerKey == "changeditems" {
                let parts = pathClean.split(separator: ",").map { segment -> String in
                    let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let titleRange = trimmed.range(of: " (title=") {
                        let idPart = String(trimmed[..<titleRange.lowerBound])
                        var inner = String(trimmed[titleRange.upperBound...])
                        if inner.hasSuffix(")") {
                            inner.removeLast()
                        }
                        let rID = redactCanonicalID(idPart, includeRaw: false, homePath: homePath, userName: userName)
                        let rTitle = redactMenuText(inner, includeRaw: false, homePath: homePath, userName: userName)
                        return "\(rID) (title=\(rTitle))"
                    }
                    return redactCanonicalID(trimmed, includeRaw: false, homePath: homePath, userName: userName)
                }
                redactedMeta[key] = parts.joined(separator: ", ")
            } else if lowerKey.contains("title") || lowerKey == "axdescription" || lowerKey == "itemtitle" {
                redactedMeta[key] = redactMenuText(pathClean, includeRaw: false, homePath: homePath, userName: userName)
            } else if pathClean.contains("::") {
                if pathClean.contains(",") {
                    let parts = pathClean.split(separator: ",").map {
                        redactCanonicalID($0.trimmingCharacters(in: .whitespacesAndNewlines), includeRaw: false, homePath: homePath, userName: userName)
                    }
                    redactedMeta[key] = parts.joined(separator: ", ")
                } else {
                    redactedMeta[key] = redactCanonicalID(pathClean, includeRaw: false, homePath: homePath, userName: userName)
                }
            } else {
                redactedMeta[key] = pathClean
            }
        }
        return DiagnosticTraceEvent(
            seq: event.seq,
            timestampISO8601: event.timestampISO8601,
            uptimeMs: event.uptimeMs,
            category: event.category,
            level: event.level,
            message: redactedMessage,
            metadata: redactedMeta
        )
    }
}

/// Thread-safe, zero-overhead-when-disabled diagnostic event recorder with bounded ring buffer
/// and background rotating JSONL persistence under `~/Library/Logs/DouhuaBar`.
public final class DiagnosticRecorder: Sendable {
    public static let enabledDefaultsKey = "DouhuaBar.DiagnosticCaptureEnabled"
    public static let shared = DiagnosticRecorder()

    public let logsDirectoryURL: URL
    public let traceFileURL: URL
    public let previousTraceFileURL: URL

    private let maxBufferedEvents: Int
    private let maxFileBytes: Int
    private let launchUptime: TimeInterval
    private let ioQueue = DispatchQueue(label: "com.douhuabar.diagnostics.io", qos: .utility)

    private struct State: Sendable {
        var isEnabled: Bool
        var nextSeq: UInt64 = 1
        var startedAt: Date?
        var sessionEventCount: Int = 0
        var buffer: [DiagnosticTraceEvent] = []
    }

    private let stateLock: OSAllocatedUnfairLock<State>

    private final class LockedISOFormatter: @unchecked Sendable {
        private let lock = NSLock()
        private let formatter: ISO8601DateFormatter = {
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return fmt
        }()

        func string(from date: Date) -> String {
            lock.lock()
            defer { lock.unlock() }
            return formatter.string(from: date)
        }
    }

    private static let isoFormatter = LockedISOFormatter()

    public init(
        logsDirectoryURL: URL? = nil,
        initialEnabled: Bool? = nil,
        maxBufferedEvents: Int = 2500,
        maxFileBytes: Int = 4 * 1024 * 1024
    ) {
        let resolvedDir: URL
        if let logsDirectoryURL {
            resolvedDir = logsDirectoryURL
        } else {
            let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
            resolvedDir = base
                .appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent("DouhuaBar", isDirectory: true)
        }
        self.logsDirectoryURL = resolvedDir
        self.traceFileURL = resolvedDir.appendingPathComponent("trace.jsonl", isDirectory: false)
        self.previousTraceFileURL = resolvedDir.appendingPathComponent("trace.prev.jsonl", isDirectory: false)
        self.maxBufferedEvents = max(16, maxBufferedEvents)
        self.maxFileBytes = max(1024, maxFileBytes)
        self.launchUptime = ProcessInfo.processInfo.systemUptime

        let enabled = initialEnabled ?? UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        let initialState = State(
            isEnabled: enabled,
            startedAt: enabled ? Date() : nil
        )
        self.stateLock = OSAllocatedUnfairLock(initialState: initialState)
    }

    public var isEnabled: Bool {
        stateLock.withLock { $0.isEnabled }
    }

    public func setEnabled(_ enabled: Bool, persistToDefaults: Bool = true) {
        if persistToDefaults {
            UserDefaults.standard.set(enabled, forKey: Self.enabledDefaultsKey)
        }

        let transition: (changed: Bool, event: DiagnosticTraceEvent?) = stateLock.withLock { state in
            guard state.isEnabled != enabled else {
                if enabled && state.startedAt == nil {
                    state.startedAt = Date()
                }
                return (false, nil)
            }
            if enabled {
                state.isEnabled = true
                state.startedAt = Date()
                let ev = makeEventLocked(
                    state: &state,
                    category: .lifecycle,
                    level: .info,
                    message: "Diagnostic capture enabled",
                    metadata: [:]
                )
                return (true, ev)
            } else {
                let ev = makeEventLocked(
                    state: &state,
                    category: .lifecycle,
                    level: .info,
                    message: "Diagnostic capture disabled",
                    metadata: ["sessionEvents": "\(state.sessionEventCount)"]
                )
                state.isEnabled = false
                state.startedAt = nil
                return (true, ev)
            }
        }

        if transition.changed, let ev = transition.event {
            enqueueWrite(event: ev)
        }
    }

    public func record(
        _ category: DiagnosticCategory,
        level: DiagnosticLevel = .info,
        _ message: @autoclosure () -> String,
        metadata: @autoclosure () -> [String: String] = [:]
    ) {
        // Fast-path: check enabled flag before evaluating message or metadata autoclosures.
        guard stateLock.withLock({ $0.isEnabled }) else { return }

        let redactedMessage = DiagnosticPrivacyRedactor.redactPaths(in: message())
        let redactedMetadata = DiagnosticPrivacyRedactor.redactDictionary(metadata())

        let event: DiagnosticTraceEvent? = stateLock.withLock { state in
            guard state.isEnabled else { return nil }
            return makeEventLocked(
                state: &state,
                category: category,
                level: level,
                message: redactedMessage,
                metadata: redactedMetadata
            )
        }

        if let event {
            enqueueWrite(event: event)
        }
    }

    public func flushSync() {
        ioQueue.sync {}
    }

    public func clearAll() {
        stateLock.withLock { state in
            state.buffer.removeAll(keepingCapacity: false)
            state.sessionEventCount = 0
            state.nextSeq = 1
            if state.isEnabled {
                state.startedAt = Date()
            }
        }
        let fmDir = logsDirectoryURL
        let traceURL = traceFileURL
        let prevURL = previousTraceFileURL
        ioQueue.sync {
            let fm = FileManager.default
            if fm.fileExists(atPath: traceURL.path) {
                try? fm.removeItem(at: traceURL)
            }
            if fm.fileExists(atPath: prevURL.path) {
                try? fm.removeItem(at: prevURL)
            }
            _ = fmDir
        }
    }

    public func currentStatus() -> DiagnosticCaptureStatus {
        let snapshot = stateLock.withLock { state in
            (state.isEnabled, state.sessionEventCount, state.buffer.count, state.startedAt)
        }
        let diskBytes = fileSize(at: traceFileURL) + fileSize(at: previousTraceFileURL)
        return DiagnosticCaptureStatus(
            isEnabled: snapshot.0,
            sessionEventCount: snapshot.1,
            bufferedEventCount: snapshot.2,
            startedAt: snapshot.3,
            diskBytes: diskBytes,
            logsDirectoryURL: logsDirectoryURL
        )
    }

    public func exportEventsSnapshot(maxCount: Int = 5000) -> [DiagnosticTraceEvent] {
        flushSync()
        let prevURL = previousTraceFileURL
        let traceURL = traceFileURL
        let limit = max(1, maxCount)

        var diskEvents: [DiagnosticTraceEvent] = []
        ioQueue.sync {
            let decoder = JSONDecoder()
            for url in [prevURL, traceURL] {
                guard let data = try? Data(contentsOf: url), !data.isEmpty,
                      let text = String(data: data, encoding: .utf8) else { continue }
                for line in text.split(whereSeparator: \.isNewline) {
                    guard let lineData = line.data(using: .utf8),
                          let ev = try? decoder.decode(DiagnosticTraceEvent.self, from: lineData) else { continue }
                    diskEvents.append(ev)
                }
            }
        }

        let memoryEvents = stateLock.withLock { $0.buffer }
        let combined: [DiagnosticTraceEvent]
        if diskEvents.isEmpty {
            combined = memoryEvents
        } else {
            let seenDiskTail = Set(diskEvents.suffix(memoryEvents.count + 64).map { "\($0.timestampISO8601)#\($0.seq)#\($0.message)" })
            var merged = diskEvents
            for ev in memoryEvents {
                let sig = "\(ev.timestampISO8601)#\(ev.seq)#\(ev.message)"
                if !seenDiskTail.contains(sig) {
                    merged.append(ev)
                }
            }
            combined = merged
        }

        if combined.count <= limit {
            return combined
        }
        return Array(combined.suffix(limit))
    }

    private func makeEventLocked(
        state: inout State,
        category: DiagnosticCategory,
        level: DiagnosticLevel,
        message: String,
        metadata: [String: String]
    ) -> DiagnosticTraceEvent {
        let seq = state.nextSeq
        state.nextSeq &+= 1
        state.sessionEventCount += 1

        let now = Date()
        let iso = Self.isoFormatter.string(from: now)
        let uptimeMs = UInt64(max(0.0, (ProcessInfo.processInfo.systemUptime - launchUptime) * 1000.0))
        let event = DiagnosticTraceEvent(
            seq: seq,
            timestampISO8601: iso,
            uptimeMs: uptimeMs,
            category: category,
            level: level,
            message: message,
            metadata: metadata
        )
        state.buffer.append(event)
        if state.buffer.count > maxBufferedEvents {
            let overflow = state.buffer.count - maxBufferedEvents
            state.buffer.removeFirst(overflow)
        }
        return event
    }

    private func enqueueWrite(event: DiagnosticTraceEvent) {
        let dirURL = logsDirectoryURL
        let traceURL = traceFileURL
        let prevURL = previousTraceFileURL
        let maxBytes = maxFileBytes

        ioQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard var lineData = try? encoder.encode(event) else { return }
            lineData.append(0x0A) // '\n'

            let fm = FileManager.default
            try? fm.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dirURL.path)

            if let attrs = try? fm.attributesOfItem(atPath: traceURL.path),
               let size = attrs[.size] as? NSNumber,
               size.intValue + lineData.count > maxBytes {
                if fm.fileExists(atPath: prevURL.path) {
                    try? fm.removeItem(at: prevURL)
                }
                try? fm.moveItem(at: traceURL, to: prevURL)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: prevURL.path)
            }

            if !fm.fileExists(atPath: traceURL.path) {
                try? lineData.write(to: traceURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: traceURL.path)
                return
            }

            if let handle = try? FileHandle(forWritingTo: traceURL) {
                do {
                    try handle.seekToEnd()
                    try handle.write(contentsOf: lineData)
                    try handle.close()
                } catch {
                    try? handle.close()
                }
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: traceURL.path)
            }
        }
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let num = attrs[.size] as? NSNumber else {
            return 0
        }
        return num.int64Value
    }
}
