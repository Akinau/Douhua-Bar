import AppKit
import CoreFoundation
import Foundation
import UniformTypeIdentifiers
import DouhuaBarCore

private final class MenuBarPlistPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    private let allowedFileName = "com.apple.MenuBar.plist"

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        if url.hasDirectoryPath {
            return true
        }
        return url.lastPathComponent == allowedFileName
    }
}

/// Reads & updates macOS Control Center and macOS 27 Group Container com.apple.MenuBar.plist preferences.
@MainActor
final class SystemMenuBarPreferencesService {
    private let bookmarkDefaultsKey = "DouhuaBar.MenuBarPlistBookmark"
    private let panelDelegate = MenuBarPlistPanelDelegate()
    nonisolated(unsafe) private var activeScopedURL: URL?
    nonisolated(unsafe) private var hasStartedSecurityScope: Bool = false
    private var didAttemptBookmarkResolution: Bool = false
    private var cachedUnbookmarkedReadableURL: (url: URL?, checkedAt: TimeInterval)?
    private let unbookmarkedProbeTTL: TimeInterval = 4.0
    private static let multiSlotSuffixRegex = try? NSRegularExpression(pattern: #"#(?:slot|win|inst)\d+$"#)

    private var activeNudgeTask: Task<Void, Never>?
    private var needsFollowUpNudge: Bool = false
    private var cachedPreferredPositions: [String: Double] = [:]
    private var cachedMenuBarPlistModDate: Date?
    private var cachedMenuBarPlistSize: Int?

    func invalidateReadabilityProbeCache() {
        cachedUnbookmarkedReadableURL = nil
    }

    private func cachedDirectReadablePlistURL() -> URL? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedUnbookmarkedReadableURL, now - cached.checkedAt < unbookmarkedProbeTTL {
            return cached.url
        }
        let resolved: URL?
        if Self.canActuallyOpenForReading(macOS27MenuBarPlistURL) {
            resolved = macOS27MenuBarPlistURL
        } else if Self.canActuallyOpenForReading(legacyMenuBarPlistURL) {
            resolved = legacyMenuBarPlistURL
        } else {
            resolved = nil
        }
        cachedUnbookmarkedReadableURL = (resolved, now)
        return resolved
    }

    func invalidatePreferredPositionsCache() {
        cachedMenuBarPlistModDate = nil
        cachedMenuBarPlistSize = nil
    }

    deinit {
        if hasStartedSecurityScope, let url = activeScopedURL {
            url.stopAccessingSecurityScopedResource()
        }
    }

    private let knownSystemModules: [(key: String, symbol: String)] = [
        ("Bluetooth", "wave.3.right.circle"),
        ("WiFi", "wifi"),
        ("AirPort", "wifi"),
        ("Battery", "battery.75percent"),
        ("Sound", "speaker.wave.2.fill"),
        ("FocusModes", "moon.fill"),
        ("DoNotDisturb", "moon.fill"),
        ("ScreenMirroring", "airplayvideo"),
        ("KeyboardBrightness", "light.max"),
        ("StageManager", "squares.leading.rectangle"),
        ("UserSwitcher", "person.crop.circle"),
        ("FaceTime", "video.fill"),
        ("Shortcuts", "square.stack.3d.up.fill"),
        ("NowPlaying", "play.circle.fill"),
        ("Display", "sun.max.fill"),
        ("AccessibilityShortcuts", "accessibility")
    ]

    /// macOS 27 real com.apple.MenuBar.plist location inside the protected Group Container.
    var macOS27MenuBarPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist", isDirectory: false)
    }

    var legacyMenuBarPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.MenuBar.plist", isDirectory: false)
    }

    /// Checks real TCC/sandbox readability by actually opening the file (POSIX `access()`/`isReadableFile`
    /// ignores macOS 27 Group Container TCC protection and returns false positives).
    private static func canActuallyOpenForReading(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        try? fh.close()
        return true
    }

    var hasMenuBarPlistBookmark: Bool {
        if resolveSessionBookmarkURL() != nil {
            return true
        }
        return cachedDirectReadablePlistURL() != nil
    }

    func openSystemMenuBarSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Presents NSOpenPanel pre-navigated directly to com.apple.MenuBar.plist (sheet if window provided) matching Figure 2.
    func requestMenuBarPlistAccess(
        attachedTo parentWindow: NSWindow? = nil,
        l10n: L10n,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.propertyList]
        panel.prompt = l10n.grantPlistBookmarkBtn
        panel.message = l10n.menuBarPlistPanelMessage
        panel.delegate = panelDelegate

        // Point directly to ~/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist
        // so Powerbox highlights and pre-selects com.apple.MenuBar.plist immediately.
        let groupDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/com.apple.MenuBar/Library/Preferences", isDirectory: true)
        if FileManager.default.fileExists(atPath: groupDir.deletingLastPathComponent().deletingLastPathComponent().path) {
            panel.directoryURL = macOS27MenuBarPlistURL
        } else {
            panel.directoryURL = legacyMenuBarPlistURL
        }

        let accessory = NSTextField(wrappingLabelWithString: l10n.menuBarPlistPanelAccessory)
        accessory.font = .systemFont(ofSize: 11.5)
        accessory.textColor = .secondaryLabelColor
        accessory.alignment = .center
        accessory.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 42))
        holder.addSubview(accessory)
        NSLayoutConstraint.activate([
            accessory.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 20),
            accessory.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -20),
            accessory.topAnchor.constraint(equalTo: holder.topAnchor, constant: 8),
            accessory.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -8)
        ])
        panel.accessoryView = holder

        let handleSelection: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self,
                  response == .OK,
                  let url = panel.url,
                  url.lastPathComponent == "com.apple.MenuBar.plist" else {
                completion?(false)
                return
            }
            if self.hasStartedSecurityScope, let prev = self.activeScopedURL {
                prev.stopAccessingSecurityScopedResource()
            }
            self.activeScopedURL = nil
            self.hasStartedSecurityScope = false
            self.didAttemptBookmarkResolution = false
            self.invalidateReadabilityProbeCache()

            let started = url.startAccessingSecurityScopedResource()
            if let bookmark = try? url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                UserDefaults.standard.set(bookmark, forKey: self.bookmarkDefaultsKey)
            }
            let readable = Self.canActuallyOpenForReading(url)
            if readable {
                self.activeScopedURL = url
                self.hasStartedSecurityScope = started
                self.didAttemptBookmarkResolution = true
                completion?(true)
                return
            }
            if started {
                url.stopAccessingSecurityScopedResource()
            }
            _ = self.resolveSessionBookmarkURL()
            completion?(self.hasMenuBarPlistBookmark)
        }

        if let parentWindow {
            panel.beginSheetModal(for: parentWindow) { response in
                Task { @MainActor in
                    handleSelection(response)
                }
            }
        } else {
            let response = panel.runModal()
            handleSelection(response)
        }
    }

    private func resolveSessionBookmarkURL() -> URL? {
        if let activeScopedURL {
            return activeScopedURL
        }
        guard !didAttemptBookmarkResolution else {
            return nil
        }
        didAttemptBookmarkResolution = true

        guard let bookmarkData = UserDefaults.standard.data(forKey: bookmarkDefaultsKey) else {
            return nil
        }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            return nil
        }
        let started = resolved.startAccessingSecurityScopedResource()
        guard Self.canActuallyOpenForReading(resolved) else {
            if started {
                resolved.stopAccessingSecurityScopedResource()
            }
            return nil
        }
        if stale, let refreshed = try? resolved.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(refreshed, forKey: bookmarkDefaultsKey)
        }
        activeScopedURL = resolved
        hasStartedSecurityScope = started
        return resolved
    }

    private func withBookmarkedPlistURL<T>(_ body: (URL) throws -> T) rethrows -> T? {
        if let scoped = resolveSessionBookmarkURL() {
            return try body(scoped)
        }
        if let direct = cachedDirectReadablePlistURL() {
            return try body(direct)
        }
        return nil
    }

    /// Reads Control Center plist & MenuBar.plist to list system status items disabled in System Settings.
    func readDisabledSystemItems() -> [DisabledSystemItemInfo] {
        var prefsDict: [String: Any] = [:]

        let ccURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.controlcenter.plist")
        if let data = try? Data(contentsOf: ccURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            for (k, v) in plist {
                prefsDict[k] = v
            }
        }

        if let mbPlist = withBookmarkedPlistURL({ url -> [String: Any]? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        }) ?? nil {
            for (k, v) in mbPlist {
                prefsDict[k] = v
            }
        }

        var result: [DisabledSystemItemInfo] = []
        var seenCanonicalKeys = Set<String>()
        let aliasMap: [String: String] = [
            "AirPort": "WiFi",
            "DoNotDisturb": "FocusModes"
        ]

        for module in knownSystemModules {
            let canonicalKey = aliasMap[module.key] ?? module.key
            let isVisible = isControlCenterModuleVisibleInMenuBar(
                moduleKey: module.key,
                canonicalKey: canonicalKey,
                diskPrefs: prefsDict
            )
            if !isVisible, seenCanonicalKeys.insert(canonicalKey).inserted {
                result.append(
                    DisabledSystemItemInfo(
                        moduleKey: canonicalKey,
                        sfSymbolName: module.symbol,
                        localizedKey: canonicalKey
                    )
                )
            }
        }

        return result
    }

    private let systemModuleJournalDefaultsKey = "DouhuaBar.SystemModuleVisibilityJournal"
    private let systemModuleJournalV2DefaultsKey = "DouhuaBar.SystemModuleVisibilityJournalV2"

    private struct SystemModuleJournalEntry: Codable {
        var currentHostInt: Int?
        var anyHostVisible: Bool?
        var anyHostVisibleCC: Bool?
    }

    private func readBoolPreference(key: String, domain: CFString, diskPrefs: [String: Any]? = nil) -> Bool? {
        if let raw = diskPrefs?[key] {
            if let b = raw as? Bool { return b }
            if let n = raw as? NSNumber { return n.boolValue }
        }
        if let live = CFPreferencesCopyAppValue(key as CFString, domain) {
            if let b = live as? Bool { return b }
            if let n = live as? NSNumber { return n.boolValue }
        }
        return nil
    }

    private func readCurrentHostIntPreference(moduleKey: String) -> Int? {
        let ccDomain = "com.apple.controlcenter" as CFString
        if let num = CFPreferencesCopyValue(
            moduleKey as CFString,
            ccDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        ) as? NSNumber,
           CFGetTypeID(num) != CFBooleanGetTypeID() {
            return num.intValue
        }
        return nil
    }

    private func isControlCenterModuleVisibleInMenuBar(
        moduleKey: String,
        canonicalKey: String? = nil,
        diskPrefs: [String: Any]? = nil
    ) -> Bool {
        let ccDomain = "com.apple.controlcenter" as CFString
        let hostInt = readCurrentHostIntPreference(moduleKey: moduleKey)
            ?? canonicalKey.flatMap { readCurrentHostIntPreference(moduleKey: $0) }
        if let hostInt, (hostInt & 8) != 0 {
            return false
        }
        let visibleKey = "NSStatusItem Visible \(moduleKey)"
        let boolPref = readBoolPreference(key: visibleKey, domain: ccDomain, diskPrefs: diskPrefs)
            ?? canonicalKey.flatMap { readBoolPreference(key: "NSStatusItem Visible \($0)", domain: ccDomain, diskPrefs: diskPrefs) }
        if let boolPref {
            if !boolPref { return false }
            return true
        }
        if let hostInt {
            let effKey = canonicalKey ?? moduleKey
            return hostInt == 18 || hostInt == 16 || (effKey == "FocusModes" && hostInt == 2)
        }
        return true
    }

    private func loadSystemModuleJournalV2() -> [String: SystemModuleJournalEntry] {
        guard let data = UserDefaults.standard.data(forKey: systemModuleJournalV2DefaultsKey),
              let decoded = try? JSONDecoder().decode([String: SystemModuleJournalEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveSystemModuleJournalV2(_ journal: [String: SystemModuleJournalEntry]) {
        if journal.isEmpty {
            UserDefaults.standard.removeObject(forKey: systemModuleJournalV2DefaultsKey)
        } else if let encoded = try? JSONEncoder().encode(journal) {
            UserDefaults.standard.set(encoded, forKey: systemModuleJournalV2DefaultsKey)
        }
    }

    /// Lists core macOS Control Center status modules and their current top-bar visibility state.
    func readAllKnownSystemModules() -> [(info: DisabledSystemItemInfo, isVisible: Bool)] {
        let managedKeys: [(key: String, symbol: String)] = [
            ("WiFi", "wifi"),
            ("Bluetooth", "wave.3.right.circle"),
            ("Battery", "battery.75percent"),
            ("Sound", "speaker.wave.2.fill"),
            ("FocusModes", "moon.fill"),
            ("ScreenMirroring", "airplayvideo"),
            ("KeyboardBrightness", "light.max"),
            ("StageManager", "squares.leading.rectangle"),
            ("UserSwitcher", "person.crop.circle"),
            ("NowPlaying", "play.circle.fill"),
            ("Display", "sun.max.fill"),
            ("AccessibilityShortcuts", "accessibility")
        ]
        return managedKeys.map { mod in
            (
                info: DisabledSystemItemInfo(moduleKey: mod.key, sfSymbolName: mod.symbol, localizedKey: mod.key),
                isVisible: isControlCenterModuleVisibleInMenuBar(moduleKey: mod.key)
            )
        }
    }

    /// Toggles visibility of a native `com.apple.controlcenter` status module across both `anyHost` booleans
    /// and macOS 27 `currentHost` integer masks, with full rollback journal logging.
    @discardableResult
    func setSystemModuleVisibility(moduleKey: String, isVisible: Bool) -> Bool {
        let visibleKey = "NSStatusItem Visible \(moduleKey)"
        let visibleCCKey = "NSStatusItem VisibleCC \(moduleKey)"
        let ccDomain = "com.apple.controlcenter" as CFString
        var journalV2 = loadSystemModuleJournalV2()
        if journalV2[moduleKey] == nil {
            journalV2[moduleKey] = SystemModuleJournalEntry(
                currentHostInt: readCurrentHostIntPreference(moduleKey: moduleKey),
                anyHostVisible: readBoolPreference(key: visibleKey, domain: ccDomain),
                anyHostVisibleCC: readBoolPreference(key: visibleCCKey, domain: ccDomain)
            )
            saveSystemModuleJournalV2(journalV2)
        }
        CFPreferencesSetValue(
            visibleKey as CFString,
            isVisible as CFBoolean,
            ccDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        CFPreferencesSetValue(
            visibleCCKey as CFString,
            isVisible as CFBoolean,
            ccDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        CFPreferencesSetValue(
            moduleKey as CFString,
            NSNumber(value: isVisible ? 18 : 24),
            ccDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
        let okAny = CFPreferencesSynchronize(ccDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let okHost = CFPreferencesSynchronize(ccDomain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        requestTrailingPositionsNudgeForLiveVisibilityRefresh()
        return okAny && okHost
    }

    /// Restores every Control Center system module previously modified by Douhua Bar.
    func restoreJournaledSystemModules() {
        let ccDomain = "com.apple.controlcenter" as CFString
        let journalV2 = loadSystemModuleJournalV2()
        var restoredAny = false

        if !journalV2.isEmpty {
            for (moduleKey, entry) in journalV2 {
                let visibleKey = "NSStatusItem Visible \(moduleKey)" as CFString
                let visibleCCKey = "NSStatusItem VisibleCC \(moduleKey)" as CFString
                let hostKey = moduleKey as CFString

                if let origVis = entry.anyHostVisible {
                    CFPreferencesSetValue(visibleKey, origVis as CFBoolean, ccDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                } else {
                    CFPreferencesSetValue(visibleKey, nil, ccDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                }
                if let origVisCC = entry.anyHostVisibleCC {
                    CFPreferencesSetValue(visibleCCKey, origVisCC as CFBoolean, ccDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                } else {
                    CFPreferencesSetValue(visibleCCKey, nil, ccDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                }
                if let origHost = entry.currentHostInt {
                    CFPreferencesSetValue(hostKey, NSNumber(value: origHost), ccDomain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
                } else {
                    CFPreferencesSetValue(hostKey, nil, ccDomain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
                }
            }
            saveSystemModuleJournalV2([:])
            restoredAny = true
        }

        if let legacyJournal = UserDefaults.standard.dictionary(forKey: systemModuleJournalDefaultsKey) as? [String: Bool],
           !legacyJournal.isEmpty {
            for (moduleKey, originalVisible) in legacyJournal where journalV2[moduleKey] == nil {
                CFPreferencesSetValue(
                    "NSStatusItem Visible \(moduleKey)" as CFString,
                    originalVisible as CFBoolean,
                    ccDomain,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesAnyHost
                )
                CFPreferencesSetValue(
                    "NSStatusItem VisibleCC \(moduleKey)" as CFString,
                    originalVisible as CFBoolean,
                    ccDomain,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesAnyHost
                )
                CFPreferencesSetValue(
                    moduleKey as CFString,
                    NSNumber(value: originalVisible ? 18 : 24),
                    ccDomain,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesCurrentHost
                )
                restoredAny = true
            }
            UserDefaults.standard.removeObject(forKey: systemModuleJournalDefaultsKey)
        }

        guard restoredAny else { return }
        CFPreferencesSynchronize(ccDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(ccDomain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        requestTrailingPositionsNudgeForLiveVisibilityRefresh()
    }

    /// Reads TrailingItemPreferredPositions directly from bookmarked com.apple.MenuBar.plist (cached by mtime/size),
    /// falling back to `com.apple.MenuBarAgent` CFPreferences domain when no bookmark exists (avoids cfprefsd sandbox spam).
    func readPreferredMenuBarPositions() -> [String: Double] {
        if let fromBookmarked: [String: Double] = withBookmarkedPlistURL({ url in
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modDate = attrs?[.modificationDate] as? Date
            let fileSize = (attrs?[.size] as? NSNumber)?.intValue
            if let cachedMod = cachedMenuBarPlistModDate,
               modDate == cachedMod,
               fileSize == cachedMenuBarPlistSize {
                return cachedPreferredPositions
            }
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let positions = plist["TrailingItemPreferredPositions"] as? [String: Any] else {
                cachedPreferredPositions = [:]
                cachedMenuBarPlistModDate = modDate
                cachedMenuBarPlistSize = fileSize
                return [:]
            }
            var out: [String: Double] = [:]
            for (key, value) in positions {
                if let num = value as? NSNumber {
                    out[key] = num.doubleValue
                }
            }
            cachedPreferredPositions = out
            cachedMenuBarPlistModDate = modDate
            cachedMenuBarPlistSize = fileSize
            return out
        }) {
            return fromBookmarked
        }

        if let live = CFPreferencesCopyAppValue(
            "TrailingItemPreferredPositions" as CFString,
            "com.apple.MenuBarAgent" as CFString
        ) as? [String: Any] {
            var out: [String: Double] = [:]
            for (key, value) in live {
                if let num = value as? NSNumber {
                    out[key] = num.doubleValue
                }
            }
            return out
        }
        return [:]
    }

    private func readFullMenuBarPlist(at url: URL) -> (plist: [String: Any], format: PropertyListSerialization.PropertyListFormat)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var format: PropertyListSerialization.PropertyListFormat = .binary
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            return nil
        }
        return (plist, format)
    }

    /// Updates TrailingItemPreferredPositions via CFPreferencesSetValue + CFPreferencesSynchronize so MenuBarAgent picks up changes live.
    @discardableResult
    func syncDividerPreferredPositionsToPlist(
        mainOffset: Double = 220.0,
        hiddenOffset: Double = 248.0,
        alwaysOffset: Double = 420.0,
        overwriteExistingMainPosition: Bool = false
    ) -> Bool {
        defer { invalidatePreferredPositionsCache() }
        let result: Bool? = withBookmarkedPlistURL { url in
            let domain = url.deletingPathExtension().path as CFString
            var positions: [String: Any] = [:]
            if let live = CFPreferencesCopyValue(
                "TrailingItemPreferredPositions" as CFString,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ) as? [String: Any] {
                positions = live
            } else if let loaded = self.readFullMenuBarPlist(at: url),
                      let diskPositions = loaded.plist["TrailingItemPreferredPositions"] as? [String: Any] {
                positions = diskPositions
            }

            let myBundle = (Bundle.main.bundleIdentifier ?? "com.douhuabar.app").lowercased()
            func existingValue(autosave: String) -> Double? {
                let targetCanonical = "status:\(myBundle)::\(autosave.lowercased())"
                guard let existingKey = positions.keys.first(where: {
                    $0.lowercased() == targetCanonical || $0.lowercased() == "\(myBundle):\(autosave.lowercased())"
                }),
                      let num = positions[existingKey] as? NSNumber else {
                    return nil
                }
                return num.doubleValue
            }
            func upsertKey(autosave: String, value: Double) {
                let targetCanonical = "status:\(myBundle)::\(autosave.lowercased())"
                if let existingKey = positions.keys.first(where: {
                    $0.lowercased() == targetCanonical || $0.lowercased() == "\(myBundle):\(autosave.lowercased())"
                }) {
                    positions[existingKey] = value
                } else {
                    positions[targetCanonical] = value
                }
            }

            let defaultsMain = UserDefaults.standard.object(forKey: "NSStatusItem Preferred Position DouhuaBar.MainToggle") as? Double
            let resolvedMainOffset = overwriteExistingMainPosition
                ? mainOffset
                : (existingValue(autosave: "DouhuaBar.MainToggle") ?? defaultsMain ?? mainOffset)
            let resolvedHiddenOffset = max(hiddenOffset, resolvedMainOffset + 24.0)
            let resolvedAlwaysOffset = max(alwaysOffset, resolvedHiddenOffset + 96.0)

            upsertKey(autosave: "DouhuaBar.MainToggle", value: resolvedMainOffset)
            upsertKey(autosave: "DouhuaBar.HiddenDivider", value: resolvedHiddenOffset)
            upsertKey(autosave: "DouhuaBar.AlwaysHiddenDivider", value: resolvedAlwaysOffset)

            CFPreferencesSetValue(
                "TrailingItemPreferredPositions" as CFString,
                positions as CFDictionary,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
            return CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        return result ?? false
    }

    /// Mouse-free macOS 27 reorder via TrailingItemPreferredPositions in com.apple.MenuBar.plist (Bartender 7 MoveHelperMenuBarAgent math).
    /// Larger numeric value = further LEFT; smaller numeric value = further RIGHT.
    @discardableResult
    func moveStatusItemInMenuBarPlist(
        bundleID: String,
        itemTitle: String = "",
        axIdentifier: String = "",
        targetSection: MenuBarSection
    ) -> Bool {
        let targetBundleLower = bundleID.lowercased()
        let myBundle = (Bundle.main.bundleIdentifier ?? "com.douhuabar.app").lowercased()
        guard !targetBundleLower.isEmpty, targetBundleLower != myBundle else { return false }

        defer { invalidatePreferredPositionsCache() }
        let result: Bool? = withBookmarkedPlistURL { url in
            let domain = url.deletingPathExtension().path as CFString
            var positionsOrNil: [String: Any]?
            if let live = CFPreferencesCopyValue(
                "TrailingItemPreferredPositions" as CFString,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ) as? [String: Any] {
                positionsOrNil = live
            } else if let loaded = self.readFullMenuBarPlist(at: url),
                      let diskPositions = loaded.plist["TrailingItemPreferredPositions"] as? [String: Any] {
                positionsOrNil = diskPositions
            }
            guard var positions = positionsOrNil else {
                return false
            }

            func numericVal(_ key: String) -> Double? {
                (positions[key] as? NSNumber)?.doubleValue
            }

            let matchingKeys = positions.keys.sorted().filter {
                guard let parsed = MenuBarAgentPlistKeyParser.parse($0) else { return false }
                return !parsed.isSystemModule && parsed.bundleIdentifier.lowercased() == targetBundleLower
            }
            let targetKey: String
            if matchingKeys.count == 1 {
                targetKey = matchingKeys[0]
            } else if matchingKeys.count > 1 {
                let rawHintTokens = [axIdentifier, itemTitle]
                    .map { raw -> String in
                        let stripped: String
                        if let regex = Self.multiSlotSuffixRegex {
                            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
                            stripped = regex.stringByReplacingMatches(in: raw, options: [], range: range, withTemplate: "")
                        } else {
                            stripped = raw
                        }
                        return stripped
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased()
                    }
                    .filter { !$0.isEmpty }
                let exactMatches = matchingKeys.filter { key in
                    guard let parsed = MenuBarAgentPlistKeyParser.parse(key) else { return false }
                    let tokenLower = parsed.itemToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !tokenLower.isEmpty && rawHintTokens.contains(tokenLower)
                }
                guard exactMatches.count == 1 else {
                    // Ambiguous multi-icon bundle: let physical Cmd+Drag move the exact target item instead of guessing.
                    return false
                }
                targetKey = exactMatches[0]
            } else {
                return false
            }

            let mainKey = positions.keys.first(where: { $0.lowercased().contains("douhuabar.maintoggle") })
            let hiddenKey = positions.keys.first(where: { $0.lowercased().contains("douhuabar.hiddendivider") })
            let alwaysKey = positions.keys.first(where: { $0.lowercased().contains("douhuabar.always") })

            let mainPos = mainKey.flatMap(numericVal) ?? 100.0
            let hiddenPos = hiddenKey.flatMap(numericVal) ?? 124.0
            let alwaysPos = alwaysKey.flatMap(numericVal) ?? max(hiddenPos + 96.0, 220.0)

            let desiredPos: Double
            switch targetSection {
            case .alwaysShown:
                let lo = Int(min(mainPos, hiddenPos))
                let hi = Int(max(mainPos, hiddenPos))
                desiredPos = (lo + 1 <= hi - 1) ? Double((lo + 1 + hi - 1) / 2) : max(0.0, Double(hi) - 10.0)
            case .hidden:
                let lo = Int(min(hiddenPos, alwaysPos))
                let hi = Int(max(hiddenPos, alwaysPos))
                desiredPos = (lo + 1 <= hi - 1) ? Double((lo + 1 + hi - 1) / 2) : hiddenPos + 12.0
            case .alwaysHidden:
                desiredPos = Double(Int(min(abs(alwaysPos), 999_000_000.0))) + 10.0
            }

            positions[targetKey] = desiredPos
            CFPreferencesSetValue(
                "TrailingItemPreferredPositions" as CFString,
                positions as CFDictionary,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
                return false
            }

            // Readback verification
            if let verify = CFPreferencesCopyValue(
                "TrailingItemPreferredPositions" as CFString,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ) as? [String: Any],
               let readVal = (verify[targetKey] as? NSNumber)?.doubleValue {
                return abs(readVal - desiredPos) < 1.0
            }
            return false
        }
        return result ?? false
    }

    /// Reads current macOS global NSStatusItemSpacing preset from -currentHost -globalDomain.
    func currentSpacingPreset() -> MenuBarSpacingPreset {
        let spacing = CFPreferencesCopyValue(
            "NSStatusItemSpacing" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        ) as? NSNumber

        guard let value = spacing?.intValue else {
            return .systemDefault
        }
        if value <= 3 { return .tight }
        if value <= 8 { return .compact }
        return .spacious
    }

    /// Writes macOS global NSStatusItemSpacing & NSStatusItemSelectionPadding cleanly via CFPreferences.
    @discardableResult
    func applySpacingPreset(_ preset: MenuBarSpacingPreset) -> Bool {
        let spacingVal = preset.spacingPixels.map { NSNumber(value: $0) }
        let paddingVal = preset.selectionPaddingPixels.map { NSNumber(value: $0) }

        CFPreferencesSetValue(
            "NSStatusItemSpacing" as CFString,
            spacingVal,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
        CFPreferencesSetValue(
            "NSStatusItemSelectionPadding" as CFString,
            paddingVal,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
        return CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
    }

    /// Serialized, coalesced live visibility refresh nudge so rapid changes never race
    /// or overwrite the restored position with a `+1.0` nudged value.
    func requestTrailingPositionsNudgeForLiveVisibilityRefresh() {
        if activeNudgeTask != nil {
            needsFollowUpNudge = true
            return
        }
        activeNudgeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.activeNudgeTask = nil
                self.needsFollowUpNudge = false
            }
            repeat {
                self.needsFollowUpNudge = false
                _ = await self.nudgeTrailingPositionsForLiveVisibilityRefresh()
            } while self.needsFollowUpNudge && !Task.isCancelled
        }
    }

    /// Bartender 7 zero-restart refresh trick (`FUN_10067ed28`): temporarily nudges a single entry in
    /// `TrailingItemPreferredPositions` by +1pt and restores only that key 150ms later so MenuBarAgent reloads
    /// `TrackedApplications` visibility immediately without killing ControlCenter or overwriting concurrent changes.
    @discardableResult
    func nudgeTrailingPositionsForLiveVisibilityRefresh() async -> Bool {
        guard let target = prepareTrailingPositionsNudge() else { return false }
        writeTrailingPositions(target.nudged, viaBookmarkedURL: target.viaBookmarkedURL, domain: target.domain)
        try? await Task.sleep(for: .milliseconds(150))
        revertSingleTrailingPositionKey(
            key: target.nudgedKey,
            originalValue: target.originalValue,
            viaBookmarkedURL: target.viaBookmarkedURL,
            domain: target.domain
        )
        return true
    }

    /// Synchronous variant used strictly during app termination (`shutdown`) so hidden items reappear immediately.
    @discardableResult
    func nudgeTrailingPositionsSyncForTeardown() -> Bool {
        guard let target = prepareTrailingPositionsNudge() else { return false }
        writeTrailingPositions(target.nudged, viaBookmarkedURL: target.viaBookmarkedURL, domain: target.domain)
        usleep(120_000)
        revertSingleTrailingPositionKey(
            key: target.nudgedKey,
            originalValue: target.originalValue,
            viaBookmarkedURL: target.viaBookmarkedURL,
            domain: target.domain
        )
        return true
    }

    private func prepareTrailingPositionsNudge() -> (
        nudgedKey: String,
        originalValue: Any,
        nudged: [String: Any],
        domain: String,
        viaBookmarkedURL: Bool
    )? {
        func buildNudge(from positions: [String: Any], domain: String, viaBookmarkedURL: Bool) -> (
            nudgedKey: String,
            originalValue: Any,
            nudged: [String: Any],
            domain: String,
            viaBookmarkedURL: Bool
        )? {
            for key in positions.keys.sorted() {
                guard let num = positions[key] as? NSNumber else { continue }
                guard CFGetTypeID(num) != CFBooleanGetTypeID() else { continue }
                let val = num.doubleValue
                guard val.isFinite, abs(val) <= 1_000_000_000.0 else { continue }
                var nudged = positions
                nudged[key] = val + 1.0
                return (key, num, nudged, domain, viaBookmarkedURL)
            }
            return nil
        }

        // Prefer `com.apple.MenuBarAgent` first (Bartender 7 `FUN_10067ed28` pattern: zero bookmark required
        // and directly triggers MenuBarAgent's live reload), falling back to bookmarked `com.apple.MenuBar.plist`.
        if let agentPositions = CFPreferencesCopyValue(
            "TrailingItemPreferredPositions" as CFString,
            "com.apple.MenuBarAgent" as CFString,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String: Any],
           !agentPositions.isEmpty,
           let built = buildNudge(from: agentPositions, domain: "com.apple.MenuBarAgent", viaBookmarkedURL: false) {
            return built
        }

        if let builtFromPlist = withBookmarkedPlistURL({ url -> (
            nudgedKey: String,
            originalValue: Any,
            nudged: [String: Any],
            domain: String,
            viaBookmarkedURL: Bool
        )? in
            let domain = url.deletingPathExtension().path
            var positions: [String: Any]?
            if let live = CFPreferencesCopyValue(
                "TrailingItemPreferredPositions" as CFString,
                domain as CFString,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ) as? [String: Any],
               !live.isEmpty {
                positions = live
            } else if let loaded = self.readFullMenuBarPlist(at: url),
                      let diskPositions = loaded.plist["TrailingItemPreferredPositions"] as? [String: Any],
                      !diskPositions.isEmpty {
                positions = diskPositions
            }
            guard let positions, !positions.isEmpty else { return nil }
            return buildNudge(from: positions, domain: domain, viaBookmarkedURL: true)
        }) ?? nil {
            return builtFromPlist
        }

        return nil
    }

    private func revertSingleTrailingPositionKey(
        key: String,
        originalValue: Any,
        viaBookmarkedURL: Bool,
        domain: String
    ) {
        var livePositions: [String: Any]?
        if viaBookmarkedURL {
            livePositions = withBookmarkedPlistURL({ url -> [String: Any]? in
                let d = url.deletingPathExtension().path as CFString
                if let live = CFPreferencesCopyValue(
                    "TrailingItemPreferredPositions" as CFString,
                    d,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesAnyHost
                ) as? [String: Any] {
                    return live
                }
                return self.readFullMenuBarPlist(at: url)?.plist["TrailingItemPreferredPositions"] as? [String: Any]
            }) ?? nil
        } else {
            livePositions = CFPreferencesCopyValue(
                "TrailingItemPreferredPositions" as CFString,
                domain as CFString,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ) as? [String: Any]
        }
        guard var updated = livePositions else { return }
        updated[key] = originalValue
        writeTrailingPositions(updated, viaBookmarkedURL: viaBookmarkedURL, domain: domain)
    }

    private func writeTrailingPositions(_ positions: [String: Any], viaBookmarkedURL: Bool, domain: String) {
        invalidatePreferredPositionsCache()
        if viaBookmarkedURL {
            _ = withBookmarkedPlistURL { url in
                let d = url.deletingPathExtension().path as CFString
                CFPreferencesSetValue(
                    "TrailingItemPreferredPositions" as CFString,
                    positions as CFDictionary,
                    d,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesAnyHost
                )
                return CFPreferencesSynchronize(d, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            }
        } else {
            let d = domain as CFString
            CFPreferencesSetValue(
                "TrailingItemPreferredPositions" as CFString,
                positions as CFDictionary,
                d,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
            CFPreferencesSynchronize(d, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
    }
}
