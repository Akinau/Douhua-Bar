import Foundation

/// Outcome of applying Douhua Bar's desired hidden-bundle set onto Control Center's `TrackedApplications` value.
public struct TrackedApplicationsMutationResult {
    public var updatedValue: Any
    public var changedBundleIDs: Set<String>
    public var matchedHiddenBundleIDs: Set<String>
    public var unmatchedHiddenBundleIDs: Set<String>
    public var updatedJournal: [String: Bool]
    public var didSanitizeKeyElements: Bool
    public var appliedStatesByKeyLower: [String: Bool]

    public init(
        updatedValue: Any,
        changedBundleIDs: Set<String>,
        matchedHiddenBundleIDs: Set<String>,
        unmatchedHiddenBundleIDs: Set<String>,
        updatedJournal: [String: Bool],
        didSanitizeKeyElements: Bool = false,
        appliedStatesByKeyLower: [String: Bool] = [:]
    ) {
        self.updatedValue = updatedValue
        self.changedBundleIDs = changedBundleIDs
        self.matchedHiddenBundleIDs = matchedHiddenBundleIDs
        self.unmatchedHiddenBundleIDs = unmatchedHiddenBundleIDs
        self.updatedJournal = updatedJournal
        self.didSanitizeKeyElements = didSanitizeKeyElements
        self.appliedStatesByKeyLower = appliedStatesByKeyLower
    }
}

/// Pure, unit-testable codec implementing Bartender 7's `TrackedApplications` (`MenuBarClientCore.TrackedApplicationsPreferences`)
/// parsing & selective `isAllowed` mutation for `group.com.apple.controlcenter.plist`.
public enum TrackedApplicationsPlistCodec {
    /// Preference keys used by `MenuBarClientCore.TrackedApplicationsPreferences` across macOS releases
    /// (macOS 27.2+ stores `trackedApplications`; earlier betas used `TrackedApplications`).
    public static let candidateKeys: [String] = ["trackedApplications", "TrackedApplications"]

    public enum StorageEncoding: Equatable {
        case array
        case propertyListData
        case jsonData
    }

    public static func decodeEntriesWithEncoding(from rawValue: Any) -> (entries: [[String: Any]], encoding: StorageEncoding)? {
        if let data = rawValue as? Data {
            if let parsed = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            ) as? [[String: Any]] {
                return (parsed, .propertyListData)
            }
            if let parsed = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                return (parsed, .jsonData)
            }
            return nil
        }
        if let string = rawValue as? String, let data = string.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            return (parsed, .jsonData)
        }
        if let array = rawValue as? [[String: Any]] {
            return (array, .array)
        }
        if let array = rawValue as? [Any] {
            let dicts = array.compactMap { $0 as? [String: Any] }
            if dicts.count == array.count {
                return (dicts, .array)
            }
        }
        return nil
    }

    public static func decodeEntries(from rawValue: Any) -> (entries: [[String: Any]], wasEncodedAsData: Bool)? {
        guard let decoded = decodeEntriesWithEncoding(from: rawValue) else { return nil }
        return (decoded.entries, decoded.encoding != .array)
    }

    static func encode(_ entries: [[String: Any]], as encoding: StorageEncoding) -> Any? {
        switch encoding {
        case .array:
            return entries
        case .propertyListData:
            return try? PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        case .jsonData:
            return try? JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys])
        }
    }

    public static func extractBundleIDs(from entry: [String: Any]) -> Set<String> {
        var result = Set<String>()

        func appendBundle(fromLocationDict dict: [String: Any]) {
            for key in ["bundle", "application", "appBundle", "bundleIdentifier"] {
                if let bundle = dict[key] as? [String: Any],
                   let id = bundle["_0"] as? String {
                    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !trimmed.isEmpty { result.insert(trimmed) }
                } else if let directID = dict[key] as? String {
                    let trimmed = directID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !trimmed.isEmpty { result.insert(trimmed) }
                }
            }
        }

        appendBundle(fromLocationDict: entry)

        if let location = entry["location"] as? [String: Any] {
            appendBundle(fromLocationDict: location)
        }

        if let menuItemLocations = entry["menuItemLocations"] as? [[String: Any]] {
            for loc in menuItemLocations {
                appendBundle(fromLocationDict: loc)
            }
        }

        return result
    }

    /// Extracts bundle IDs strictly from the entry's top-level or `location` dictionary,
    /// ignoring child `menuItemLocations` entries (which may embed helper/CLI tools run inside a host app).
    public static func extractPrimaryHostBundleIDs(from entry: [String: Any]) -> Set<String> {
        var result = Set<String>()

        func appendBundle(fromLocationDict dict: [String: Any]) {
            for key in ["bundle", "application", "appBundle", "bundleIdentifier"] {
                if let bundle = dict[key] as? [String: Any],
                   let id = bundle["_0"] as? String {
                    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !trimmed.isEmpty { result.insert(trimmed) }
                } else if let directID = dict[key] as? String {
                    let trimmed = directID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !trimmed.isEmpty { result.insert(trimmed) }
                }
            }
        }

        appendBundle(fromLocationDict: entry)
        if let location = entry["location"] as? [String: Any] {
            appendBundle(fromLocationDict: location)
        }
        return result
    }

    public static func extractAdhocBinaryPaths(from entry: [String: Any]) -> Set<String> {
        var result = Set<String>()

        func insertStandardizedPath(_ rawPath: String) {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if let url = URL(string: trimmed), url.isFileURL {
                result.insert(url.standardizedFileURL.path)
            } else {
                result.insert(URL(fileURLWithPath: trimmed).standardizedFileURL.path)
            }
        }

        func appendPath(fromLocationDict dict: [String: Any]) {
            for key in ["adhocBinary", "binary", "url", "executable"] {
                if let adhoc = dict[key] as? [String: Any] {
                    if let payload = adhoc["_0"] as? [String: Any],
                       let relative = payload["relative"] as? String {
                        insertStandardizedPath(relative)
                    } else if let directPayload = adhoc["_0"] as? String {
                        insertStandardizedPath(directPayload)
                    } else if let relative = adhoc["relative"] as? String {
                        insertStandardizedPath(relative)
                    }
                } else if let directPath = dict[key] as? String {
                    insertStandardizedPath(directPath)
                }
            }
        }

        appendPath(fromLocationDict: entry)
        if let location = entry["location"] as? [String: Any] {
            appendPath(fromLocationDict: location)
        }
        if let menuItemLocations = entry["menuItemLocations"] as? [[String: Any]] {
            for loc in menuItemLocations {
                appendPath(fromLocationDict: loc)
            }
        }

        return result
    }

    /// Swift `Codable` encodes `Dictionary<TrackedApplicationLocation, TrackedApplication>` as a flat
    /// alternating array `[Key_0, Value_0, Key_1, Value_1, ...]`.
    /// Key elements (`TrackedApplicationLocation`) have `bundle` / `adhocBinary` directly at top level
    /// with NO `location` and NO `menuItemLocations`, and MUST NEVER carry `isAllowed`.
    public static func isTrackedApplicationKeyElement(_ entry: [String: Any]) -> Bool {
        entry["location"] == nil
            && entry["menuItemLocations"] == nil
            && (entry["bundle"] != nil || entry["adhocBinary"] != nil)
    }

    public static func verifyValueEntryStates(
        rawTrackedApplications: Any,
        expectedStatesByKeyLower: [String: Bool]
    ) -> Bool {
        guard let decoded = decodeEntriesWithEncoding(from: rawTrackedApplications) else {
            return false
        }
        var matchedKeys = Set<String>()
        for entry in decoded.entries {
            if isTrackedApplicationKeyElement(entry) {
                if entry["isAllowed"] != nil {
                    return false
                }
                continue
            }
            let entryBundles = extractBundleIDs(from: entry)
            let entryPathKeys = Set(extractAdhocBinaryPaths(from: entry).map { $0.lowercased() })
            let allKeys = entryBundles.union(entryPathKeys)
            let actualAllowed = (entry["isAllowed"] as? Bool) ?? true
            for key in allKeys {
                if let expected = expectedStatesByKeyLower[key] {
                    matchedKeys.insert(key)
                    if actualAllowed != expected {
                        return false
                    }
                }
            }
        }
        return expectedStatesByKeyLower.keys.allSatisfy { matchedKeys.contains($0) }
    }

    public static func overlayPendingStates(
        rawTrackedApplications: Any,
        pendingStatesByKeyLower: [String: Bool]
    ) -> (rawValue: Any, matchedOnDiskKeys: Set<String>)? {
        guard !pendingStatesByKeyLower.isEmpty,
              let decoded = decodeEntriesWithEncoding(from: rawTrackedApplications) else {
            return nil
        }
        var entries = decoded.entries
        var didModify = false
        var matchedOnDiskKeys = Set<String>()

        for idx in entries.indices {
            var entry = entries[idx]
            if isTrackedApplicationKeyElement(entry) {
                continue
            }
            let entryBundles = extractBundleIDs(from: entry)
            let entryPathKeys = Set(extractAdhocBinaryPaths(from: entry).map { $0.lowercased() })
            let allKeys = entryBundles.union(entryPathKeys)
            let diskAllowed = (entry["isAllowed"] as? Bool) ?? true

            var targetAllowed: Bool?
            for key in allKeys {
                if let pending = pendingStatesByKeyLower[key] {
                    if diskAllowed == pending {
                        matchedOnDiskKeys.insert(key)
                    } else {
                        targetAllowed = pending
                    }
                }
            }
            if let targetAllowed, diskAllowed != targetAllowed {
                entry["isAllowed"] = targetAllowed
                entries[idx] = entry
                didModify = true
            }
        }

        if !didModify {
            return (rawTrackedApplications, matchedOnDiskKeys)
        }
        guard let encoded = encode(entries, as: decoded.encoding) else {
            return nil
        }
        return (encoded, matchedOnDiskKeys)
    }

    public static func applyDesiredHiddenBundles(
        rawTrackedApplications: Any,
        desiredHiddenBundles: Set<String>,
        protectedBundles: Set<String>,
        runningAppPathsByBundleLower: [String: String],
        runningAppExecutablePathsByBundleLower: [String: String] = [:],
        alwaysShownBundles: Set<String> = [],
        forceAllowBundles: Set<String> = [],
        preserveJournalKeysForRestored: Bool = false,
        existingJournal: [String: Bool]
    ) -> TrackedApplicationsMutationResult? {
        guard let decoded = decodeEntriesWithEncoding(from: rawTrackedApplications) else {
            return nil
        }

        let protectedLower = Set(protectedBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
        let isProtectedBundle: (String) -> Bool = { bid in
            protectedLower.contains(bid) || bid.hasPrefix("com.apple.")
        }
        let alwaysShownLower = Set(alwaysShownBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
        let forceAllowLower = Set(forceAllowBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
            .filter { !isProtectedBundle($0) }
        let desiredHiddenLower = Set(desiredHiddenBundles.map { $0.lowercased() }.filter { !$0.isEmpty })
            .filter { !isProtectedBundle($0) }
            .subtracting(alwaysShownLower)
            .filter { bid in
                !forceAllowLower.contains(where: { $0 == bid || BundleIdentityMatcher.areRelated(bid, $0) })
            }

        var normalizedPathsByBundleLower: [String: String] = [:]
        for (bid, path) in runningAppPathsByBundleLower where !bid.isEmpty && !path.isEmpty {
            normalizedPathsByBundleLower[bid.lowercased()] = URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
        }

        var normalizedExecPathsByBundleLower: [String: String] = [:]
        for (bid, path) in runningAppExecutablePathsByBundleLower where !bid.isEmpty && !path.isEmpty {
            normalizedExecPathsByBundleLower[bid.lowercased()] = URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
        }

        var entries = decoded.entries
        var updatedJournal: [String: Bool] = [:]
        for (k, _) in existingJournal {
            let lower = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !lower.isEmpty {
                // Douhua Bar strictly writes `isAllowed = false` to conceal items; restore target is always `true`.
                updatedJournal[lower] = true
            }
        }

        var changedBundleIDs = Set<String>()
        var matchedHiddenBundleIDs = Set<String>()
        var activelyHiddenJournalKeys = Set<String>()
        var keysToRemoveFromJournal = Set<String>()
        var allSeenTrackingKeys = Set<String>()
        var didSanitizeKeyElements = false
        var appliedStatesByKeyLower: [String: Bool] = [:]

        func matchBundles(
            against targetsLower: Set<String>,
            entryBundles: Set<String>,
            entryPathKeys: Set<String>
        ) -> Set<String> {
            guard !targetsLower.isEmpty else { return [] }
            var matched = entryBundles.intersection(targetsLower)
            if !entryBundles.isEmpty {
                for targetBid in targetsLower where !matched.contains(targetBid) {
                    if entryBundles.contains(where: { BundleIdentityMatcher.areRelated(targetBid, $0) }) {
                        matched.insert(targetBid)
                    }
                }
            }
            if !entryPathKeys.isEmpty {
                for targetBid in targetsLower where !matched.contains(targetBid) {
                    if let expectedBundlePath = normalizedPathsByBundleLower[targetBid],
                       entryPathKeys.contains(expectedBundlePath) {
                        matched.insert(targetBid)
                    } else if let expectedExecPath = normalizedExecPathsByBundleLower[targetBid],
                              entryPathKeys.contains(expectedExecPath) {
                        matched.insert(targetBid)
                    }
                }
            }
            return matched
        }

        for idx in entries.indices {
            var entry = entries[idx]

            if isTrackedApplicationKeyElement(entry) {
                if entry["isAllowed"] != nil {
                    entry.removeValue(forKey: "isAllowed")
                    entries[idx] = entry
                    didSanitizeKeyElements = true
                }
                continue
            }

            let entryBundles = extractBundleIDs(from: entry)
            let primaryHostBundles = extractPrimaryHostBundleIDs(from: entry)
            let entryPathKeys = Set(extractAdhocBinaryPaths(from: entry).map { $0.lowercased() })

            allSeenTrackingKeys.formUnion(entryBundles)
            allSeenTrackingKeys.formUnion(entryPathKeys)

            let journalKeysForEntry: Set<String> = {
                var keys = Set<String>()
                for bid in entryBundles where updatedJournal[bid] != nil {
                    keys.insert(bid)
                }
                for pathKey in entryPathKeys where updatedJournal[pathKey] != nil {
                    keys.insert(pathKey)
                }
                return keys
            }()

            let currentAllowed: Bool = (entry["isAllowed"] as? Bool) ?? true

            if entryBundles.contains(where: isProtectedBundle) {
                let isForceHealProtected = currentAllowed == false
                    && entryBundles.contains(where: { $0 == "com.douhuabar.app" || $0 == "com.apple.terminal" })
                if !journalKeysForEntry.isEmpty || isForceHealProtected {
                    let originalAllowed = isForceHealProtected
                        ? true
                        : journalKeysForEntry.compactMap { updatedJournal[$0] }.contains(true)
                    if currentAllowed != originalAllowed {
                        entry["isAllowed"] = originalAllowed
                        entries[idx] = entry
                        changedBundleIDs.formUnion(entryBundles.isEmpty ? journalKeysForEntry : entryBundles)
                        let stateKeys = entryBundles.union(entryPathKeys)
                        for key in (stateKeys.isEmpty ? journalKeysForEntry : stateKeys) {
                            appliedStatesByKeyLower[key] = originalAllowed
                        }
                    }
                    if !preserveJournalKeysForRestored {
                        keysToRemoveFromJournal.formUnion(journalKeysForEntry)
                    }
                }
                continue
            }

            let matchedForceAllow = matchBundles(
                against: forceAllowLower,
                entryBundles: entryBundles,
                entryPathKeys: entryPathKeys
            )
            let matchedAlwaysShown = matchBundles(
                against: alwaysShownLower,
                entryBundles: entryBundles,
                entryPathKeys: entryPathKeys
            )
            let primaryHostAllowsHiding: Bool = primaryHostBundles.isEmpty
                || primaryHostBundles.contains(where: { hostBid in
                    desiredHiddenLower.contains(hostBid)
                        || desiredHiddenLower.contains(where: { BundleIdentityMatcher.areRelated(hostBid, $0) })
                })
            let matchedHidden: Set<String>
            if matchedForceAllow.isEmpty
                && matchedAlwaysShown.isEmpty
                && primaryHostAllowsHiding
                && entryBundles.isDisjoint(with: alwaysShownLower) {
                matchedHidden = matchBundles(
                    against: Set(desiredHiddenLower),
                    entryBundles: entryBundles,
                    entryPathKeys: entryPathKeys
                )
            } else {
                matchedHidden = []
            }

            if !matchedHidden.isEmpty {
                matchedHiddenBundleIDs.formUnion(matchedHidden)
                let combinedKeys = entryBundles.union(entryPathKeys)
                let trackingKeys: Set<String> = combinedKeys.isEmpty ? matchedHidden : combinedKeys
                let wasManagedByUs = !journalKeysForEntry.isEmpty
                // Preserve entries already disabled in macOS System Settings (`currentAllowed == false && !wasManagedByUs`)
                // so unhiding or quitting never turns them back on.
                if currentAllowed == true || wasManagedByUs {
                    activelyHiddenJournalKeys.formUnion(trackingKeys)
                    allSeenTrackingKeys.formUnion(trackingKeys)
                    for key in trackingKeys {
                        if updatedJournal[key] == nil || updatedJournal[key] == false {
                            updatedJournal[key] = true
                        }
                    }
                    if currentAllowed != false {
                        entry["isAllowed"] = false
                        entries[idx] = entry
                        changedBundleIDs.formUnion(matchedHidden)
                        for key in trackingKeys {
                            appliedStatesByKeyLower[key] = false
                        }
                    }
                }
            } else if !matchedForceAllow.isEmpty || !matchedAlwaysShown.isEmpty {
                let wasManagedByUs = !journalKeysForEntry.isEmpty
                let shouldForceAllow = !matchedForceAllow.isEmpty || wasManagedByUs
                if shouldForceAllow {
                    let forcedKeys = matchedForceAllow.union(matchedAlwaysShown)
                    if currentAllowed != true {
                        entry["isAllowed"] = true
                        entries[idx] = entry
                        changedBundleIDs.formUnion(forcedKeys)
                        let stateKeys = entryBundles.union(entryPathKeys)
                        for key in (stateKeys.isEmpty ? forcedKeys : stateKeys) {
                            appliedStatesByKeyLower[key] = true
                        }
                    }
                    if !preserveJournalKeysForRestored {
                        keysToRemoveFromJournal.formUnion(journalKeysForEntry)
                    }
                }
            } else if !journalKeysForEntry.isEmpty {
                // Previously hidden by Douhua Bar, now no longer hidden -> restore original `isAllowed` value.
                // Defer journal key removal until AFTER the loop so duplicate value entries all restore cleanly.
                let originalAllowed = journalKeysForEntry.compactMap { updatedJournal[$0] }.contains(true)
                if currentAllowed != originalAllowed {
                    entry["isAllowed"] = originalAllowed
                    entries[idx] = entry
                    changedBundleIDs.formUnion(entryBundles.isEmpty ? journalKeysForEntry : entryBundles)
                    let stateKeys = entryBundles.union(entryPathKeys)
                    for key in (stateKeys.isEmpty ? journalKeysForEntry : stateKeys) {
                        appliedStatesByKeyLower[key] = originalAllowed
                    }
                }
                if !preserveJournalKeysForRestored {
                    keysToRemoveFromJournal.formUnion(journalKeysForEntry)
                }
            }
        }

        if !preserveJournalKeysForRestored {
            for key in keysToRemoveFromJournal where !activelyHiddenJournalKeys.contains(key) {
                updatedJournal.removeValue(forKey: key)
            }
            for key in Array(updatedJournal.keys)
                where !allSeenTrackingKeys.contains(key) && !activelyHiddenJournalKeys.contains(key) {
                updatedJournal.removeValue(forKey: key)
            }
        }

        let unmatchedHiddenBundleIDs = Set(desiredHiddenLower).subtracting(matchedHiddenBundleIDs)
        let reencodedValue: Any
        if changedBundleIDs.isEmpty && !didSanitizeKeyElements {
            reencodedValue = rawTrackedApplications
        } else {
            guard let encoded = encode(entries, as: decoded.encoding) else {
                return nil
            }
            reencodedValue = encoded
        }

        return TrackedApplicationsMutationResult(
            updatedValue: reencodedValue,
            changedBundleIDs: changedBundleIDs,
            matchedHiddenBundleIDs: matchedHiddenBundleIDs,
            unmatchedHiddenBundleIDs: unmatchedHiddenBundleIDs,
            updatedJournal: updatedJournal,
            didSanitizeKeyElements: didSanitizeKeyElements,
            appliedStatesByKeyLower: appliedStatesByKeyLower
        )
    }
}
