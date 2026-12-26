import Foundation
import os

/// Persists Douhua Bar settings safely using atomic JSON writes and portable import/export bundles.
public final class PersistenceStore: Sendable {
    public let fileURL: URL
    private let ioQueue = DispatchQueue(label: "com.douhuabar.persistence.io", qos: .utility)
    private let pendingSnapshotLock = OSAllocatedUnfairLock<DouhuaBarSettings?>(initialState: nil)

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.fileURL = appSupport
                .appendingPathComponent("DouhuaBar", isDirectory: true)
                .appendingPathComponent("config.v1.json", isDirectory: false)
        }
    }

    public func loadWithRecovery() -> (settings: DouhuaBarSettings, backupURL: URL?, failed: Bool) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return (.defaultSettings(), nil, false)
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return (try JSONDecoder().decode(DouhuaBarSettings.self, from: data), nil, false)
        } catch {
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("config.corrupt-\(UUID().uuidString).json")
            let copied = (try? FileManager.default.copyItem(at: fileURL, to: backup)) != nil
            return (.defaultSettings(), copied ? backup : nil, true)
        }
    }

    public func load() -> DouhuaBarSettings {
        loadWithRecovery().settings
    }

    private static func tightenPermissions(dir: URL? = nil, file: URL? = nil) {
        let fm = FileManager.default
        if let dir {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        if let file {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    public func save(_ settings: DouhuaBarSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
        Self.tightenPermissions(dir: dir, file: fileURL)
        if settings.dotfilesSyncEnabled {
            try? syncDotfiles(settings)
        }
    }

    /// Coalesces rapid updates and writes the latest settings snapshot off the main actor on a serial utility queue.
    public func saveAsync(
        _ settings: DouhuaBarSettings,
        onError: (@Sendable (Error) -> Void)? = nil
    ) {
        let shouldSchedule = pendingSnapshotLock.withLock { pending -> Bool in
            let wasEmpty = (pending == nil)
            pending = settings
            return wasEmpty
        }
        guard shouldSchedule else { return }
        ioQueue.async { [self] in
            while true {
                let next: DouhuaBarSettings? = pendingSnapshotLock.withLock { pending in
                    let current = pending
                    pending = nil
                    return current
                }
                guard let snapshot = next else { break }
                do {
                    try self.save(snapshot)
                } catch {
                    onError?(error)
                }
            }
        }
    }

    /// Synchronously drains any queued async saves (optionally replacing with `finalSnapshot`), used during shutdown.
    public func flushPendingSavesSync(_ finalSnapshot: DouhuaBarSettings? = nil) throws {
        if let finalSnapshot {
            pendingSnapshotLock.withLock { $0 = finalSnapshot }
        }
        try ioQueue.sync {
            while true {
                let next: DouhuaBarSettings? = pendingSnapshotLock.withLock { pending in
                    let current = pending
                    pending = nil
                    return current
                }
                guard let snapshot = next else { break }
                try self.save(snapshot)
            }
        }
    }

    public var snapshotsDirectoryURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("snapshots", isDirectory: true)
    }

    public var dotfilesURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/douhua-bar/config.json", isDirectory: false)
    }

    public var knownTopologyURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("knownItemsTopology.v1.json", isDirectory: false)
    }

    public func loadKnownTopology() -> [String: [PersistedStatusItemTemplate]] {
        guard FileManager.default.fileExists(atPath: knownTopologyURL.path),
              let data = try? Data(contentsOf: knownTopologyURL),
              let decoded = try? JSONDecoder().decode([String: [PersistedStatusItemTemplate]].self, from: data) else {
            return [:]
        }
        return Self.sanitizeTopology(decoded)
    }

    public func saveKnownTopology(_ topology: [String: [PersistedStatusItemTemplate]]) {
        let sanitized = Self.sanitizeTopology(topology)
        let dir = knownTopologyURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(sanitized) {
            try? data.write(to: knownTopologyURL, options: .atomic)
            Self.tightenPermissions(dir: dir, file: knownTopologyURL)
        }
    }

    private static func sanitizeTopology(
        _ topology: [String: [PersistedStatusItemTemplate]]
    ) -> [String: [PersistedStatusItemTemplate]] {
        var sanitized: [String: [PersistedStatusItemTemplate]] = [:]
        for (rawBid, templates) in topology {
            let bidLower = rawBid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !bidLower.isEmpty,
                  !bidLower.hasPrefix("com.apple."),
                  !bidLower.hasPrefix("pid."),
                  bidLower != "com.douhuabar.app" else {
                continue
            }
            var seenKeys = Set<String>()
            var cleanList: [PersistedStatusItemTemplate] = []
            for tpl in templates {
                let cid = tpl.key.canonicalID
                guard !MenuBarIdentityReconciler.isMultiInstanceCanonicalID(cid),
                      MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: cid) == nil,
                      seenKeys.insert(cid).inserted else {
                    continue
                }
                cleanList.append(tpl)
            }
            if !cleanList.isEmpty {
                sanitized[bidLower] = cleanList
            }
        }
        return sanitized
    }

    public func syncDotfiles(_ settings: DouhuaBarSettings) throws {
        let dir = dotfilesURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: dotfilesURL, options: .atomic)
        Self.tightenPermissions(dir: dir, file: dotfilesURL)
    }

    /// Saves a rolling snapshot (up to 15 retained) for one-click rollback.
    @discardableResult
    public func saveRollingSnapshot(_ settings: DouhuaBarSettings) throws -> ConfigSnapshotMeta {
        let dir = snapshotsDirectoryURL
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        Self.tightenPermissions(dir: dir)
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        let stamp = fmt.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let name = "snapshot-\(stamp)-\(UUID().uuidString.prefix(4)).json"
        let dst = dir.appendingPathComponent(name, isDirectory: false)
        try exportSettings(settings, to: dst)

        let all = listSnapshots()
        if all.count > 15 {
            for old in all.dropFirst(15) {
                try? FileManager.default.removeItem(at: old.url)
            }
        }
        return ConfigSnapshotMeta(filename: name, createdAt: Date(), url: dst)
    }

    public func listSnapshots() -> [ConfigSnapshotMeta] {
        let dir = snapshotsDirectoryURL
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .map { url in
                let vals = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                let date = vals?.contentModificationDate ?? vals?.creationDate ?? Date.distantPast
                return ConfigSnapshotMeta(filename: url.lastPathComponent, createdAt: date, url: url)
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Imports layout sections/options from an Ice or Bartender preferences plist when present.
    public func importFromExternalOrganizerPlist(
        at plistURL: URL,
        into base: DouhuaBarSettings
    ) throws -> DouhuaBarSettings {
        let data = try Data(contentsOf: plistURL)
        guard let raw = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return base
        }
        var updated = base
        var profile = updated.activeProfile

        // Parse Ice (`com.jordanbaird.Ice.plist`) defaults keys.
        if let enableHover = raw["ShowOnHover"] as? Bool ?? raw["MouseOverMenuBarShowsItems"] as? Bool {
            updated.enableHoverTrigger = enableHover
        }
        if let hoverDelay = (raw["ShowOnHoverDelay"] as? NSNumber)?.doubleValue, hoverDelay.isFinite, hoverDelay >= 0 {
            let ms = hoverDelay <= 10.0 ? hoverDelay * 1000.0 : hoverDelay
            let range = DouhuaBarSettings.hoverTriggerDelayRange
            updated.hoverTriggerDelayMs = max(range.lowerBound, min(range.upperBound, Int(ms.rounded())))
        }
        if let enableScroll = raw["ShowOnScroll"] as? Bool {
            updated.enableScrollTrigger = enableScroll
        }
        if let useIceBar = raw["UseIceBar"] as? Bool {
            profile.preferFloatingBar = useIceBar
            updated.primaryClickAction = useIceBar ? .floatingBar : .inlineExpand
        }
        if let showIceIcon = raw["ShowIceIcon"] as? Bool {
            updated.hideMainStatusIcon = !showIceIcon
        }
        if let autoRehide = raw["AutoRehide"] as? Bool {
            profile.autoCollapseEnabled = autoRehide
        }
        if let rehideInterval = (raw["RehideInterval"] as? NSNumber)?.doubleValue, rehideInterval.isFinite, rehideInterval > 0 {
            profile.autoCollapseDelay = max(2.0, min(120.0, rehideInterval))
        }

        // Parse Bartender (`com.surteesstudios.Bartender.plist`) keys.
        if let autoHideDelay = (raw["BartenderAutoHideTime"] as? NSNumber)?.doubleValue
            ?? (raw["AutoHideDelay"] as? NSNumber)?.doubleValue,
           autoHideDelay.isFinite {
            profile.autoCollapseEnabled = autoHideDelay > 0
            if autoHideDelay > 0 {
                profile.autoCollapseDelay = max(2.0, min(120.0, autoHideDelay))
            }
        }
        if let useBartenderBar = raw["UseBartenderBar"] as? Bool {
            profile.preferFloatingBar = useBartenderBar
        }

        func mapSection(from rawValue: Any) -> MenuBarSection? {
            if let num = rawValue as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                switch num.intValue {
                case 0: return .alwaysShown
                case 1: return .hidden
                case 2: return .alwaysHidden
                default: return nil
                }
            }
            if let str = rawValue as? String {
                switch str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "alwaysshow", "alwaysshown", "shown", "show", "visible":
                    return .alwaysShown
                case "hide", "hidden", "folded":
                    return .hidden
                case "alwayshide", "alwayshidden", "always-hidden", "vaulted":
                    return .alwaysHidden
                default:
                    return nil
                }
            }
            if let dict = rawValue as? [String: Any] {
                for key in ["visibility", "section", "controlState", "state"] {
                    if let nested = dict[key], let mapped = mapSection(from: nested) {
                        return mapped
                    }
                }
            }
            return nil
        }

        func normalizeBartenderKey(_ rawKey: String) -> String? {
            var trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.lowercased().hasPrefix("status:") {
                trimmed = String(trimmed.dropFirst("status:".count))
            }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("com.surteesstudios.bartender") || lower.hasPrefix("com.apple.controlcenter") {
                return nil
            }
            if trimmed.contains("::") {
                return trimmed
            }
            return "\(trimmed)::default"
        }

        func applyBartenderItemsDict(_ dict: [String: Any]) {
            for (rawKey, rawVal) in dict {
                guard let section = mapSection(from: rawVal),
                      let canonical = normalizeBartenderKey(rawKey) else {
                    continue
                }
                profile.itemSections[canonical] = section
            }
        }

        for topKey in ["BartenderItems", "ControlledItems", "itemVisibility"] {
            if let dict = raw[topKey] as? [String: Any] {
                applyBartenderItemsDict(dict)
            }
        }
        if let profileSettings = raw["ProfileSettings"] as? [String: Any] {
            let candidateProfileDict: [String: Any]?
            if let active = profileSettings["activeProfile"] as? [String: Any] {
                candidateProfileDict = active
            } else if let profilesArr = profileSettings["profiles"] as? [[String: Any]] {
                candidateProfileDict = profilesArr.first
            } else {
                candidateProfileDict = profileSettings.values.compactMap { $0 as? [String: Any] }.first
            }
            if let pDict = candidateProfileDict {
                for nestedKey in ["ControlledItems", "BartenderItems", "itemVisibility"] {
                    if let itemsDict = pDict[nestedKey] as? [String: Any] {
                        applyBartenderItemsDict(itemsDict)
                    }
                }
            }
        }

        // Preserve legacy / simple `"ItemSections"` dict support.
        if let sections = raw["ItemSections"] as? [String: String] {
            for (bundleKey, secName) in sections {
                guard let normalizedKey = normalizeBartenderKey(bundleKey) else { continue }
                switch secName.lowercased() {
                case "hidden", "folded":
                    profile.itemSections[normalizedKey] = .hidden
                case "alwayshidden", "always-hidden", "vaulted":
                    profile.itemSections[normalizedKey] = .alwaysHidden
                default:
                    profile.itemSections[normalizedKey] = .alwaysShown
                }
            }
        }
        if let idx = updated.profiles.firstIndex(where: { $0.id == profile.id }) {
            updated.profiles[idx] = profile
        }
        return updated
    }

    public func exportSettings(_ settings: DouhuaBarSettings, to destinationURL: URL) throws {
        let bundle = DouhuaBarExportBundle(settings: settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)
        try data.write(to: destinationURL, options: .atomic)
        Self.tightenPermissions(file: destinationURL)
    }

    public func importSettings(from sourceURL: URL) throws -> DouhuaBarSettings {
        let data = try Data(contentsOf: sourceURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        struct ImportProbe: Decodable {
            let formatVersion: Int?
            let profiles: [BarProfile]?
        }
        let probe = try decoder.decode(ImportProbe.self, from: data)
        if probe.formatVersion != nil {
            let bundle = try decoder.decode(DouhuaBarExportBundle.self, from: data)
            guard !bundle.settings.profiles.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return bundle.settings
        }
        guard let profiles = probe.profiles, !profiles.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try decoder.decode(DouhuaBarSettings.self, from: data)
    }
}
