import AppKit
import CoreFoundation
import Foundation
import UniformTypeIdentifiers
import DouhuaBarCore

private final class ControlCenterPlistPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    private let allowedFileName = "group.com.apple.controlcenter.plist"

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        if url.hasDirectoryPath {
            return true
        }
        return url.lastPathComponent == allowedFileName
    }
}

/// Manages per-app menu bar visibility on macOS 27 by updating `TrackedApplications` (`isAllowed`)
/// inside `group.com.apple.controlcenter.plist` via a single-file security-scoped
/// bookmark (Bartender 7 Compatibility Mode pattern), leaving Focus Mode, Clock, and unhidden items 100% native.
@MainActor
final class ControlCenterVisibilityService {
    private let bookmarkDefaultsKey = "DouhuaBar.ControlCenterPlistBookmark"
    private let journalDefaultsKey = "DouhuaBar.CompatibilityVisibilityJournal"
    private let knownAppPathsDefaultsKey = "DouhuaBar.KnownMenuBarAppPaths"
    private let knownExecPathsDefaultsKey = "DouhuaBar.KnownMenuBarExecPaths"
    private let allowedFileName = "group.com.apple.controlcenter.plist"
    private let pendingWriteTTL: TimeInterval = 20.0
    private let panelDelegate = ControlCenterPlistPanelDelegate()

    private(set) var isActive: Bool = false
    private(set) var activeConcealedBundleIDs: Set<String> = []
    private(set) var unmatchedHiddenBundleIDs: Set<String> = []
    private(set) var lastErrorDescription: String?

    var hasPendingRecoveryJournal: Bool { !visibilityJournal.isEmpty }

    var onNeedReconcile: (() -> Void)?

    private var temporaryRevealLeases: [UUID: String] = [:]
    private var extraTemporaryRevealBundlesLower: Set<String> = []
    private var globalSuspensionLeases: [UUID: String] = [:]
    private var visibilityJournal: [String: Bool] = [:]
    private var knownAppPathsByBundleLower: [String: String] = [:]
    private var knownExecPathsByBundleLower: [String: String] = [:]
    private var pendingWrites: [String: (allowed: Bool, writtenAt: Date)] = [:]
    private var lastAppliedHiddenSet: Set<String>?
    private var lastAppliedForceAllowSet: Set<String> = []
    private var lastAppliedProtectedSet: Set<String> = []
    private var lastAppliedAlwaysShownSet: Set<String> = []
    private var resolvedPlistFormat: PropertyListSerialization.PropertyListFormat = .binary

    var activeTemporaryRevealBundles: Set<String> {
        Set(temporaryRevealLeases.values)
    }

    // Session-persistent security-scoped URL cache so we never spam `scopedbookmarksagent` on periodic polls.
    nonisolated(unsafe) private var activeScopedURL: URL?
    nonisolated(unsafe) private var hasStartedSecurityScope: Bool = false
    private var didAttemptBookmarkResolution: Bool = false
    private var cachedUnbookmarkedReadable: (value: Bool, checkedAt: TimeInterval)?
    private let unbookmarkedProbeTTL: TimeInterval = 4.0

    func invalidateReadabilityProbeCache() {
        cachedUnbookmarkedReadable = nil
    }

    private func cachedDirectReadability() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedUnbookmarkedReadable, now - cached.checkedAt < unbookmarkedProbeTTL {
            return cached.value
        }
        let readable = Self.canActuallyOpenForReading(controlCenterGroupPlistURL)
        cachedUnbookmarkedReadable = (readable, now)
        return readable
    }

    private var journalFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("DouhuaBar", isDirectory: true)
            .appendingPathComponent("compatibilityVisibilityJournal.json", isDirectory: false)
    }

    var controlCenterGroupPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist",
                isDirectory: false
            )
    }

    init() {
        loadKnownPathsFromDefaults()
        loadJournalFromDisk()
    }

    deinit {
        if hasStartedSecurityScope, let url = activeScopedURL {
            url.stopAccessingSecurityScopedResource()
        }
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

    var hasControlCenterPlistAccess: Bool {
        resolveActivePlistURL() != nil
    }

    func requestControlCenterPlistAccess(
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
        panel.message = l10n.controlCenterPlistPanelMessage
        panel.delegate = panelDelegate
        panel.directoryURL = controlCenterGroupPlistURL

        let accessory = NSTextField(wrappingLabelWithString: l10n.controlCenterPlistPanelAccessory)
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
            guard let self, response == .OK, let url = panel.url, url.lastPathComponent == self.allowedFileName else {
                completion?(false)
                return
            }
            self.releaseActiveSecurityScope()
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
                self.lastErrorDescription = nil
                self.lastAppliedHiddenSet = nil
                self.lastAppliedForceAllowSet = []
                self.lastAppliedProtectedSet = []
                self.lastAppliedAlwaysShownSet = []
                self.unmatchedHiddenBundleIDs = []
                completion?(true)
                return
            }
            if started {
                url.stopAccessingSecurityScopedResource()
            }
            self.didAttemptBookmarkResolution = false
            _ = self.resolveSessionPlistURL()
            completion?(self.hasControlCenterPlistAccess)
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

    func beginTemporaryReveal(bundleID: String, triggerImmediateReconcile: Bool = true) -> UUID {
        let token = UUID()
        temporaryRevealLeases[token] = bundleID
        if triggerImmediateReconcile {
            onNeedReconcile?()
        }
        return token
    }

    func endTemporaryReveal(_ token: UUID, triggerImmediateReconcile: Bool = true) {
        let removed = temporaryRevealLeases.removeValue(forKey: token)
        if removed != nil && triggerImmediateReconcile {
            onNeedReconcile?()
        }
    }

    func beginGlobalSuspension(reason: String, triggerImmediateReconcile: Bool = true) -> UUID {
        let token = UUID()
        globalSuspensionLeases[token] = reason
        if triggerImmediateReconcile {
            onNeedReconcile?()
        }
        return token
    }

    func endGlobalSuspension(_ token: UUID, triggerImmediateReconcile: Bool = true) {
        let removed = globalSuspensionLeases.removeValue(forKey: token)
        if removed != nil && triggerImmediateReconcile {
            onNeedReconcile?()
        }
    }

    func isBundleConcealed(_ bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        guard !lower.isEmpty else { return false }
        let tempRevealed = Set(temporaryRevealLeases.values.map { $0.lowercased() }).union(extraTemporaryRevealBundlesLower)
        if tempRevealed.contains(where: { $0 == lower || BundleIdentityMatcher.areRelated(lower, $0) }) {
            return false
        }
        return activeConcealedBundleIDs.contains { existing in
            let existingLower = existing.lowercased()
            return existingLower == lower || BundleIdentityMatcher.areRelated(lower, existingLower)
        }
    }

    func invalidateCachedHiddenState() {
        lastAppliedHiddenSet = nil
        lastAppliedForceAllowSet = []
        lastAppliedProtectedSet = []
        lastAppliedAlwaysShownSet = []
    }

    func reconcile(
        desiredHiddenBundles: Set<String>,
        protectedBundles: Set<String>,
        runningAppPathsByBundleLower: [String: String],
        runningAppExecutablePathsByBundleLower: [String: String] = [:],
        alwaysShownBundles: Set<String> = [],
        extraTemporaryRevealBundles: Set<String> = [],
        menuBarPrefs: SystemMenuBarPreferencesService
    ) {
        let protectedLower = Set(protectedBundles.map { $0.lowercased() })
        extraTemporaryRevealBundlesLower = Set(extraTemporaryRevealBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
        let tempRevealedLower = Set(temporaryRevealLeases.values.map { $0.lowercased() }).union(extraTemporaryRevealBundlesLower)

        let effectiveHidden: Set<String>
        if !globalSuspensionLeases.isEmpty {
            effectiveHidden = []
        } else {
            effectiveHidden = Set(
                desiredHiddenBundles
                    .map { $0.lowercased() }
                    .filter { bid in
                        !bid.isEmpty
                            && !protectedLower.contains(bid)
                            && !tempRevealedLower.contains(where: { $0 == bid || BundleIdentityMatcher.areRelated(bid, $0) })
                    }
            )
        }

        let mergedAppPaths = mergeKnownPaths(
            runningAppPathsByBundleLower,
            allowedKeys: effectiveHidden,
            into: &knownAppPathsByBundleLower,
            defaultsKey: knownAppPathsDefaultsKey
        )
        let mergedExecPaths = mergeKnownPaths(
            runningAppExecutablePathsByBundleLower,
            allowedKeys: effectiveHidden,
            into: &knownExecPathsByBundleLower,
            defaultsKey: knownExecPathsDefaultsKey
        )

        let preserveJournal = !globalSuspensionLeases.isEmpty || !tempRevealedLower.isEmpty
        let needsJournalRestore = effectiveHidden.isEmpty && !visibilityJournal.isEmpty && !preserveJournal
        let journaledTempReveal = tempRevealedLower.intersection(Set(visibilityJournal.keys))
        let alwaysShownLower = Set(alwaysShownBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
        let accountedFor = activeConcealedBundleIDs.union(unmatchedHiddenBundleIDs)
        if lastErrorDescription == nil,
           lastAppliedHiddenSet == effectiveHidden,
           lastAppliedForceAllowSet == journaledTempReveal,
           lastAppliedProtectedSet == protectedLower,
           lastAppliedAlwaysShownSet == alwaysShownLower,
           effectiveHidden.isSubset(of: accountedFor),
           !needsJournalRestore {
            return
        }

        let applied = applyEffectiveHiddenBundles(
            effectiveHidden,
            protectedBundles: protectedLower,
            runningAppPathsByBundleLower: mergedAppPaths,
            runningAppExecutablePathsByBundleLower: mergedExecPaths,
            alwaysShownBundles: alwaysShownBundles,
            forceAllowBundles: journaledTempReveal,
            preserveJournalKeysForRestored: preserveJournal
        )

        guard let applied else {
            return
        }

        if !applied.changedBundleIDs.isEmpty || applied.didSanitizeKeyElements {
            menuBarPrefs.requestTrailingPositionsNudgeForLiveVisibilityRefresh()
        }
    }

    func restoreAllAndDeactivate(
        menuBarPrefs: SystemMenuBarPreferencesService?,
        additionalForceAllowBundles: Set<String> = [],
        triggerSyncNudgeForTeardown: Bool = false
    ) {
        temporaryRevealLeases.removeAll()
        extraTemporaryRevealBundlesLower.removeAll()
        globalSuspensionLeases.removeAll()

        let additionalLower = Set(
            additionalForceAllowBundles
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && !$0.hasPrefix("com.apple.") }
        )

        guard !visibilityJournal.isEmpty || !activeConcealedBundleIDs.isEmpty || !additionalLower.isEmpty || isActive else {
            isActive = false
            activeConcealedBundleIDs = []
            unmatchedHiddenBundleIDs = []
            lastAppliedHiddenSet = nil
            lastAppliedForceAllowSet = []
            lastAppliedProtectedSet = []
            lastAppliedAlwaysShownSet = []
            lastErrorDescription = nil
            return
        }

        let journalBundles = Set(visibilityJournal.keys.filter { !$0.hasPrefix("/") })
        let forceAllow = additionalLower
        let mergedAppPaths = mergeKnownPaths(
            RunningAppCache.shared.appPathsByBundleLower,
            allowedKeys: additionalLower.union(journalBundles),
            into: &knownAppPathsByBundleLower,
            defaultsKey: knownAppPathsDefaultsKey
        )
        let mergedExecPaths = mergeKnownPaths(
            RunningAppCache.shared.executablePathsByBundleLower,
            allowedKeys: additionalLower.union(journalBundles),
            into: &knownExecPathsByBundleLower,
            defaultsKey: knownExecPathsDefaultsKey
        )
        let result = applyEffectiveHiddenBundles(
            [],
            protectedBundles: Set(NativeHidingPlanner.protectedBundleIDs.map { $0.lowercased() }),
            runningAppPathsByBundleLower: mergedAppPaths,
            runningAppExecutablePathsByBundleLower: mergedExecPaths,
            forceAllowBundles: forceAllow,
            preserveJournalKeysForRestored: false
        )

        if let result {
            if !result.changedBundleIDs.isEmpty || result.didSanitizeKeyElements {
                if triggerSyncNudgeForTeardown {
                    _ = menuBarPrefs?.nudgeTrailingPositionsSyncForTeardown()
                } else {
                    menuBarPrefs?.requestTrailingPositionsNudgeForLiveVisibilityRefresh()
                }
            }
            if result.updatedJournal.isEmpty {
                visibilityJournal.removeAll()
                clearJournalFromDisk()
            }
            DiagnosticRecorder.shared.record(
                .hiding,
                "Control Center restoreAllAndDeactivate completed",
                metadata: [
                    "changedCount": "\(result.changedBundleIDs.count)",
                    "forceAllowCount": "\(forceAllow.count)",
                    "teardownSync": "\(triggerSyncNudgeForTeardown)",
                    "remainingJournal": "\(result.updatedJournal.count)"
                ]
            )
        } else {
            DiagnosticRecorder.shared.record(
                .hiding,
                level: .warn,
                "Control Center restoreAllAndDeactivate returned nil",
                metadata: ["error": lastErrorDescription ?? "unknown"]
            )
        }

        isActive = false
        activeConcealedBundleIDs = []
        unmatchedHiddenBundleIDs = []
        lastAppliedHiddenSet = nil
        lastAppliedForceAllowSet = []
        lastAppliedProtectedSet = []
        lastAppliedAlwaysShownSet = []
    }

    /// Key actually used by the running macOS build (`trackedApplications` on macOS 27.2+, `TrackedApplications` earlier).
    private var resolvedTrackedKey: String = TrackedApplicationsPlistCodec.candidateKeys[0]
    private(set) var plistWasReadable: Bool = false

    private func pruneExpiredPendingWrites(now: Date = Date()) {
        pendingWrites = pendingWrites.filter { now.timeIntervalSince($0.value.writtenAt) <= pendingWriteTTL }
    }

    private func readPlistAndTracked(at url: URL) -> (fullPlist: [String: Any]?, rawTracked: Any?) {
        // Bartender 7 pattern (`_unnamed.c:607234-607268`): MenuBarAgent reads `trackedApplications`
        // strictly through `cfprefsd`, so consult the bookmarked plist's domain first.
        let domain = url.deletingPathExtension().path as CFString
        _ = CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        for key in TrackedApplicationsPlistCodec.candidateKeys {
            if let prefTracked = CFPreferencesCopyValue(
                key as CFString,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ),
               TrackedApplicationsPlistCodec.decodeEntriesWithEncoding(from: prefTracked) != nil {
                resolvedTrackedKey = key
                plistWasReadable = true
                return (nil, prefTracked)
            }
        }

        // Disk fallback (only when CFPreferencesCopyValue has no entry yet), overlaid with pendingWrites.
        var parsedPlist: [String: Any]?
        var format: PropertyListSerialization.PropertyListFormat = .binary
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] {
            parsedPlist = plist
            resolvedPlistFormat = format
            plistWasReadable = true
            var foundTracked: Any?
            for key in TrackedApplicationsPlistCodec.candidateKeys {
                if let tracked = plist[key] {
                    resolvedTrackedKey = key
                    foundTracked = tracked
                    break
                }
            }
            if foundTracked == nil,
               let match = plist.first(where: { $0.key.lowercased() == "trackedapplications" }) {
                resolvedTrackedKey = match.key
                foundTracked = match.value
            }
            if let tracked = foundTracked {
                pruneExpiredPendingWrites()
                if !pendingWrites.isEmpty {
                    let pendingMap = pendingWrites.mapValues(\.allowed)
                    if let overlaid = TrackedApplicationsPlistCodec.overlayPendingStates(
                        rawTrackedApplications: tracked,
                        pendingStatesByKeyLower: pendingMap
                    ) {
                        for matchedKey in overlaid.matchedOnDiskKeys {
                            pendingWrites.removeValue(forKey: matchedKey)
                        }
                        return (parsedPlist, overlaid.rawValue)
                    }
                }
                return (parsedPlist, tracked)
            }
        } else {
            plistWasReadable = Self.canActuallyOpenForReading(url)
        }
        return (parsedPlist, nil)
    }

    private func applyEffectiveHiddenBundles(
        _ effectiveHiddenLower: Set<String>,
        protectedBundles: Set<String>,
        runningAppPathsByBundleLower: [String: String],
        runningAppExecutablePathsByBundleLower: [String: String] = [:],
        alwaysShownBundles: Set<String> = [],
        forceAllowBundles: Set<String> = [],
        preserveJournalKeysForRestored: Bool = false
    ) -> TrackedApplicationsMutationResult? {
        guard let url = resolveActivePlistURL() else {
            lastErrorDescription = "Control Center plist access required (please grant access to group.com.apple.controlcenter.plist)"
            return nil
        }

        let initial = readPlistAndTracked(at: url)
        guard let rawTracked = initial.rawTracked else {
            if effectiveHiddenLower.isEmpty && visibilityJournal.isEmpty {
                // Nothing to hide and nothing to restore: an absent list is a healthy, no-op state.
                lastErrorDescription = nil
                lastAppliedHiddenSet = effectiveHiddenLower
                lastAppliedForceAllowSet = forceAllowBundles
                lastAppliedProtectedSet = protectedBundles
                lastAppliedAlwaysShownSet = Set(alwaysShownBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
                activeConcealedBundleIDs = []
                unmatchedHiddenBundleIDs = []
                isActive = false
                return TrackedApplicationsMutationResult(
                    updatedValue: [] as [[String: Any]],
                    changedBundleIDs: [],
                    matchedHiddenBundleIDs: [],
                    unmatchedHiddenBundleIDs: [],
                    updatedJournal: [:]
                )
            }
            if plistWasReadable {
                lastErrorDescription = "Menu bar app list not found in \(url.lastPathComponent) yet — open System Settings › Menu Bar once so macOS creates it"
            } else {
                invalidateSessionURLOnIOError()
                lastErrorDescription = "Cannot read \(url.lastPathComponent) — please re-authorize \(allowedFileName)"
            }
            return nil
        }

        guard let result = TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
            rawTrackedApplications: rawTracked,
            desiredHiddenBundles: effectiveHiddenLower,
            protectedBundles: protectedBundles,
            runningAppPathsByBundleLower: runningAppPathsByBundleLower,
            runningAppExecutablePathsByBundleLower: runningAppExecutablePathsByBundleLower,
            alwaysShownBundles: alwaysShownBundles,
            forceAllowBundles: forceAllowBundles,
            preserveJournalKeysForRestored: preserveJournalKeysForRestored,
            existingJournal: visibilityJournal
        ) else {
            lastErrorDescription = "Failed to decode TrackedApplications"
            DiagnosticRecorder.shared.record(
                .hiding,
                level: .error,
                "Failed to decode TrackedApplications plist"
            )
            return nil
        }

        // Phase 1: Crash-safe additive journal persist BEFORE touching `trackedApplications`
        // (never remove restored keys until AFTER persistence is verified).
        var preWriteJournal = visibilityJournal
        var preWriteChanged = false
        for (k, v) in result.updatedJournal {
            if preWriteJournal[k] == nil || (preWriteJournal[k] == false && v == true) {
                preWriteJournal[k] = v
                preWriteChanged = true
            }
        }
        if preWriteChanged {
            visibilityJournal = preWriteJournal
            saveJournalToDisk()
        }

        if !result.changedBundleIDs.isEmpty || result.didSanitizeKeyElements {
            let domain = url.deletingPathExtension().path as CFString
            CFPreferencesSetValue(
                resolvedTrackedKey as CFString,
                result.updatedValue as AnyObject,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
            let synced = CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            if !synced {
                // Fallback to direct file write only if CFPreferencesSynchronize reports failure.
                var fallbackPlist = initial.fullPlist
                if fallbackPlist == nil,
                   let data = try? Data(contentsOf: url),
                   let parsed = try? PropertyListSerialization.propertyList(
                       from: data,
                       options: [],
                       format: &resolvedPlistFormat
                   ) as? [String: Any] {
                    fallbackPlist = parsed
                }
                guard var fullPlist = fallbackPlist else {
                    lastErrorDescription = "Cannot sync \(url.lastPathComponent)"
                    DiagnosticRecorder.shared.record(
                        .hiding,
                        level: .error,
                        "Control Center plist sync failed with no fallback dictionary"
                    )
                    return nil
                }
                fullPlist[resolvedTrackedKey] = result.updatedValue
                guard let serialized = try? PropertyListSerialization.data(
                    fromPropertyList: fullPlist,
                    format: resolvedPlistFormat,
                    options: 0
                ) else {
                    lastErrorDescription = "Cannot serialize \(url.lastPathComponent)"
                    DiagnosticRecorder.shared.record(
                        .hiding,
                        level: .error,
                        "Control Center plist serialization failed"
                    )
                    return nil
                }
                do {
                    try serialized.write(to: url, options: [.atomic])
                } catch {
                    invalidateSessionURLOnIOError()
                    lastErrorDescription = "Cannot write \(url.lastPathComponent) — please re-authorize \(allowedFileName)"
                    DiagnosticRecorder.shared.record(
                        .hiding,
                        level: .error,
                        "Control Center plist write failed",
                        metadata: ["error": error.localizedDescription]
                    )
                    return nil
                }
            }

            let now = Date()
            for (k, allowed) in result.appliedStatesByKeyLower {
                if allowed && result.updatedJournal[k] == nil {
                    pendingWrites.removeValue(forKey: k)
                } else {
                    pendingWrites[k] = (allowed: allowed, writtenAt: now)
                }
            }
        }

        // Phase 3: Persist final journal (including any key removals).
        if result.updatedJournal != visibilityJournal {
            visibilityJournal = result.updatedJournal
            if result.updatedJournal.isEmpty {
                clearJournalFromDisk()
            } else {
                saveJournalToDisk()
            }
        }

        lastErrorDescription = nil
        lastAppliedHiddenSet = effectiveHiddenLower
        lastAppliedForceAllowSet = forceAllowBundles
        lastAppliedProtectedSet = protectedBundles
        lastAppliedAlwaysShownSet = Set(alwaysShownBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
        activeConcealedBundleIDs = result.matchedHiddenBundleIDs
        unmatchedHiddenBundleIDs = result.unmatchedHiddenBundleIDs
        isActive = !result.matchedHiddenBundleIDs.isEmpty
        if !result.changedBundleIDs.isEmpty || !result.unmatchedHiddenBundleIDs.isEmpty || result.didSanitizeKeyElements {
            DiagnosticRecorder.shared.record(
                .hiding,
                level: result.unmatchedHiddenBundleIDs.isEmpty ? .info : .warn,
                "Control Center plist reconciled",
                metadata: [
                    "desiredCount": "\(effectiveHiddenLower.count)",
                    "changed": result.changedBundleIDs.sorted().joined(separator: ","),
                    "matched": result.matchedHiddenBundleIDs.sorted().joined(separator: ","),
                    "unmatched": result.unmatchedHiddenBundleIDs.sorted().joined(separator: ","),
                    "sanitizedKeys": "\(result.didSanitizeKeyElements)",
                    "journalCount": "\(result.updatedJournal.count)"
                ]
            )
        }
        return result
    }

    struct ControlCenterEngineDiagnosticSnapshot: Codable, Sendable {
        let isActive: Bool
        let hasPlistAccess: Bool
        let hasPendingRecoveryJournal: Bool
        let resolvedTrackedKey: String
        let plistWasReadable: Bool
        let activeConcealedBundles: [String]
        let unmatchedHiddenBundles: [String]
        let activeTemporaryRevealBundles: [String]
        let globalSuspensionReasons: [String]
        let journalEntriesRedacted: [String: Bool]
        let pendingWritesCount: Int
        let lastErrorDescription: String?
    }

    struct TrackedAppDiagnosticEntry: Codable, Sendable {
        let bundleID: String?
        let redactedBinaryPath: String?
        let isAllowed: Bool?
        let menuItemLocationCount: Int
    }

    func diagnosticSnapshot() -> ControlCenterEngineDiagnosticSnapshot {
        var redactedJournal: [String: Bool] = [:]
        for (k, v) in visibilityJournal {
            redactedJournal[DiagnosticPrivacyRedactor.redactPaths(in: k)] = v
        }
        return ControlCenterEngineDiagnosticSnapshot(
            isActive: isActive,
            hasPlistAccess: hasControlCenterPlistAccess,
            hasPendingRecoveryJournal: hasPendingRecoveryJournal,
            resolvedTrackedKey: resolvedTrackedKey,
            plistWasReadable: plistWasReadable,
            activeConcealedBundles: activeConcealedBundleIDs.sorted(),
            unmatchedHiddenBundles: unmatchedHiddenBundleIDs.sorted(),
            activeTemporaryRevealBundles: activeTemporaryRevealBundles.sorted(),
            globalSuspensionReasons: globalSuspensionLeases.values.sorted(),
            journalEntriesRedacted: redactedJournal,
            pendingWritesCount: pendingWrites.count,
            lastErrorDescription: lastErrorDescription
        )
    }

    func readTrackedApplicationsDiagnosticSummary() -> [TrackedAppDiagnosticEntry]? {
        guard hasControlCenterPlistAccess,
              let url = resolveActivePlistURL() else {
            return nil
        }
        let domain = url.deletingPathExtension().path as CFString
        var rawTracked: Any?
        for key in TrackedApplicationsPlistCodec.candidateKeys {
            if let val = CFPreferencesCopyValue(
                key as CFString,
                domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ),
               TrackedApplicationsPlistCodec.decodeEntriesWithEncoding(from: val) != nil {
                rawTracked = val
                break
            }
        }
        if rawTracked == nil,
           let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            for key in TrackedApplicationsPlistCodec.candidateKeys {
                if let val = plist[key] {
                    rawTracked = val
                    break
                }
            }
        }
        guard let rawTracked,
              let decoded = TrackedApplicationsPlistCodec.decodeEntriesWithEncoding(from: rawTracked) else {
            return nil
        }
        return decoded.entries.map { entry in
            let bundleID = (entry["bundleIdentifier"] as? String)
                ?? (entry["bundleID"] as? String)
            let rawPath = (entry["adhocBinary"] as? String)
                ?? (entry["executablePath"] as? String)
                ?? (entry["path"] as? String)
                ?? (entry["bundlePath"] as? String)
            let allowed = (entry["isAllowed"] as? Bool)
                ?? (entry["isAllowed"] as? NSNumber)?.boolValue
            let locationsCount = (entry["menuItemLocations"] as? [Any])?.count
                ?? (entry["menuItemLocations"] as? [String: Any])?.count
                ?? 0
            return TrackedAppDiagnosticEntry(
                bundleID: bundleID,
                redactedBinaryPath: rawPath.map { DiagnosticPrivacyRedactor.redactPaths(in: $0) },
                isAllowed: allowed,
                menuItemLocationCount: locationsCount
            )
        }
    }

    private func invalidateSessionURLOnIOError() {
        releaseActiveSecurityScope()
        didAttemptBookmarkResolution = false
        invalidateReadabilityProbeCache()
    }

    private func releaseActiveSecurityScope() {
        if hasStartedSecurityScope, let url = activeScopedURL {
            url.stopAccessingSecurityScopedResource()
        }
        activeScopedURL = nil
        hasStartedSecurityScope = false
    }

    private func resolveSessionPlistURL() -> URL? {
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

    private func resolveActivePlistURL() -> URL? {
        if let scoped = resolveSessionPlistURL() {
            return scoped
        }
        if cachedDirectReadability() {
            return controlCenterGroupPlistURL
        }
        return nil
    }

    private func loadKnownPathsFromDefaults() {
        if let appPaths = UserDefaults.standard.dictionary(forKey: knownAppPathsDefaultsKey) as? [String: String] {
            let cleaned = appPaths.filter { !$0.key.lowercased().hasPrefix("com.apple.") }
            knownAppPathsByBundleLower = cleaned
            if cleaned.count != appPaths.count {
                UserDefaults.standard.set(cleaned, forKey: knownAppPathsDefaultsKey)
            }
        }
        if let execPaths = UserDefaults.standard.dictionary(forKey: knownExecPathsDefaultsKey) as? [String: String] {
            let cleaned = execPaths.filter { !$0.key.lowercased().hasPrefix("com.apple.") }
            knownExecPathsByBundleLower = cleaned
            if cleaned.count != execPaths.count {
                UserDefaults.standard.set(cleaned, forKey: knownExecPathsDefaultsKey)
            }
        }
    }

    private func mergeKnownPaths(
        _ incoming: [String: String],
        allowedKeys: Set<String>,
        into store: inout [String: String],
        defaultsKey: String
    ) -> [String: String] {
        var changed = false
        var combined = store
        for (bundle, path) in incoming {
            let lower = bundle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty, !path.isEmpty else { continue }
            combined[lower] = path
            guard !lower.hasPrefix("com.apple."), allowedKeys.contains(lower) else { continue }
            if store[lower] != path {
                store[lower] = path
                changed = true
            }
        }
        if changed {
            UserDefaults.standard.set(store, forKey: defaultsKey)
        }
        return combined
    }

    private func loadJournalFromDisk() {
        var merged: [String: Bool] = [:]
        var hadLegacyFalse = false

        if let defaultsDict = UserDefaults.standard.dictionary(forKey: journalDefaultsKey) as? [String: Bool] {
            for (k, v) in defaultsDict {
                let lower = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !lower.isEmpty else { continue }
                if !v { hadLegacyFalse = true }
                // Restore target for any item journaled by Douhua Bar is strictly `true`.
                merged[lower] = true
            }
        }

        if let data = try? Data(contentsOf: journalFileURL),
           let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) {
            for (k, v) in decoded {
                let lower = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !lower.isEmpty else { continue }
                if !v { hadLegacyFalse = true }
                merged[lower] = true
            }
        }

        visibilityJournal = merged
        if hadLegacyFalse {
            saveJournalToDisk()
            invalidateCachedHiddenState()
        }
    }

    private func saveJournalToDisk() {
        UserDefaults.standard.set(visibilityJournal, forKey: journalDefaultsKey)
        let dir = journalFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(visibilityJournal) {
            try? data.write(to: journalFileURL, options: .atomic)
        }
    }

    private func clearJournalFromDisk() {
        UserDefaults.standard.removeObject(forKey: journalDefaultsKey)
        try? FileManager.default.removeItem(at: journalFileURL)
    }
}
