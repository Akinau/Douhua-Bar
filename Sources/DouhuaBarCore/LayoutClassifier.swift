import Foundation
import os
import CoreGraphics

public struct DividerBoundaries: Equatable, Sendable {
    public var hiddenDividerMaxX: Double?
    public var hiddenDividerMinX: Double?
    public var alwaysHiddenDividerMaxX: Double?
    public var alwaysHiddenDividerMinX: Double?
    public var mainToggleMinX: Double?

    public init(
        hiddenDividerMaxX: Double? = nil,
        hiddenDividerMinX: Double? = nil,
        alwaysHiddenDividerMaxX: Double? = nil,
        alwaysHiddenDividerMinX: Double? = nil,
        mainToggleMinX: Double? = nil
    ) {
        self.hiddenDividerMaxX = hiddenDividerMaxX
        self.hiddenDividerMinX = hiddenDividerMinX
        self.alwaysHiddenDividerMaxX = alwaysHiddenDividerMaxX
        self.alwaysHiddenDividerMinX = alwaysHiddenDividerMinX
        self.mainToggleMinX = mainToggleMinX
    }
}

public enum LayoutClassifier {

    public static func classifySection(
        itemBounds: CodableRect,
        boundaries: DividerBoundaries,
        savedPreference: MenuBarSection? = nil,
        ignoreDividerGeometryForSavedRules: Bool = false,
        defaultSectionForUnsaved: MenuBarSection = .alwaysShown,
        validScreenMinX: Double? = nil
    ) -> (section: MenuBarSection, isOffscreen: Bool) {
        let midX = itemBounds.midX
        let minX = validScreenMinX ?? 0.0
        let isOffscreen = itemBounds.x + itemBounds.width <= minX || itemBounds.x < minX - 50

        if ignoreDividerGeometryForSavedRules {
            return (savedPreference ?? defaultSectionForUnsaved, isOffscreen)
        }

        if !isOffscreen {
            // Anything physically visible to the right of mainToggle or uncollapsed hiddenDivider is genuinely shown on the bar.
            if let mainMin = boundaries.mainToggleMinX, midX >= mainMin - 2.0 {
                return (.alwaysShown, false)
            }
            if let rightBoundary = boundaries.hiddenDividerMaxX ?? boundaries.mainToggleMinX, midX >= rightBoundary - 2.0 {
                return (.alwaysShown, false)
            }
        }

        if isOffscreen {
            if savedPreference == .alwaysHidden {
                return (.alwaysHidden, true)
            }
            return (.hidden, true)
        }

        if let alwaysMinX = boundaries.alwaysHiddenDividerMinX, midX < alwaysMinX + 1.0 {
            return (.alwaysHidden, false)
        }

        if let alwaysMaxX = boundaries.alwaysHiddenDividerMaxX, midX < alwaysMaxX + 1.0 {
            return (.alwaysHidden, false)
        }

        if let hiddenMinX = boundaries.hiddenDividerMinX, midX < hiddenMinX + 1.0 {
            return (.hidden, false)
        }

        return (savedPreference ?? .alwaysShown, false)
    }

    public static func recommendedSection(bundleIdentifier: String, title: String) -> MenuBarSection {
        let lowerBundle = bundleIdentifier.lowercased()
        let lowerTitle = title.lowercased()

        if lowerBundle == "com.apple.controlcenter" || lowerBundle == "com.apple.systemuiserver" {
            if lowerTitle.contains("clock") || lowerTitle.contains("时间") || lowerTitle.contains("時計") ||
               lowerTitle.contains("wifi") || lowerTitle.contains("wi-fi") ||
               lowerTitle.contains("battery") || lowerTitle.contains("电池") || lowerTitle.contains("バッテリー") ||
               lowerTitle.contains("control") || lowerTitle.contains("控制中心") || lowerTitle.contains("コントロール") ||
               lowerTitle.contains("focus") || lowerTitle.contains("专注") || lowerTitle.contains("集中") {
                return .alwaysShown
            }
            return .hidden
        }

        if lowerBundle.contains("1password") ||
           lowerBundle.contains("raycast") ||
           lowerBundle.contains("alfred") ||
           lowerBundle.contains("input") {
            return .alwaysShown
        }

        return .hidden
    }

    public static func rankItems(
        _ items: [MenuBarItemSnapshot],
        query: String
    ) -> [MenuBarItemSnapshot] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return items.sorted { lhs, rhs in
                let lRank = sectionPriority(lhs.section)
                let rRank = sectionPriority(rhs.section)
                if lRank != rRank { return lRank < rRank }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        }

        let needle = trimmed.lowercased()
        let scored: [(item: MenuBarItemSnapshot, score: Int)] = items.compactMap { item in
            let score = fuzzyScore(query: needle, item: item)
            guard score > 0 else { return nil }
            return (item, score)
        }

        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.displayName.localizedCaseInsensitiveCompare(rhs.item.displayName) == .orderedAscending
        }.map(\.item)
    }

    public static func rankSubMenuActions(
        _ nodes: [SubMenuActionNode],
        query: String
    ) -> [SubMenuActionNode] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Array(nodes.prefix(24)) }

        let scored: [(node: SubMenuActionNode, score: Int)] = nodes.compactMap { node in
            let score = fuzzyTextScore(query: trimmed, primary: node.title, corpus: node.displayPath)
            guard score > 0 else { return nil }
            return (node, score)
        }

        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.node.displayPath.localizedCaseInsensitiveCompare(rhs.node.displayPath) == .orderedAscending
        }.map(\.node)
    }

    private static func sectionPriority(_ section: MenuBarSection) -> Int {
        switch section {
        case .hidden: return 0
        case .alwaysHidden: return 1
        case .alwaysShown: return 2
        }
    }

    public static func fuzzyScore(query: String, item: MenuBarItemSnapshot) -> Int {
        let baseScore = fuzzyTextScore(
            query: query,
            primary: item.displayName,
            corpus: "\(item.ownerName) \(item.searchableText)",
            pinyinCorpus: "\(item.ownerName) \(item.key.itemTitle)"
        )
        return baseScore
    }

    private static let pinyinCache = OSAllocatedUnfairLock<[String: (full: String, initials: String)]>(initialState: [:])
    private static let pinyinCacheLimit = 4096

    private static func isPureASCII(_ text: String) -> Bool {
        text.utf8.allSatisfy { $0 < 0x80 }
    }

    /// Dual-engine matching supporting exact/prefix/substring, subsequence, and native Chinese Pinyin + initials.
    public static func fuzzyTextScore(query: String, primary: String, corpus: String, pinyinCorpus: String? = nil) -> Int {
        let pLower = primary.lowercased()
        let cLower = corpus.lowercased()

        if pLower == query { return 1000 }
        if pLower.hasPrefix(query) { return 800 }
        if pLower.contains(query) { return 620 }
        if cLower.contains(query) { return 480 }

        // Native CFStringTransform Pinyin & initials match (zero external dictionary),
        // skipping ICU conversion when query is non-ASCII or target text is already pure ASCII.
        let canMatchPinyin = !query.isEmpty && isPureASCII(query)
        var computedPrimaryPinyin: (full: String, initials: String)?
        if canMatchPinyin && !isPureASCII(primary) {
            let primaryPinyin = pinyinForms(for: primary)
            computedPrimaryPinyin = primaryPinyin
            if primaryPinyin.initials.hasPrefix(query) { return 560 }
            if primaryPinyin.initials.contains(query) { return 460 }
            if primaryPinyin.full.contains(query) { return 420 }
        }

        let pCorpus = pinyinCorpus ?? corpus
        if canMatchPinyin && !isPureASCII(pCorpus) {
            let corpusPinyin = pinyinForms(for: pCorpus)
            if corpusPinyin.initials.contains(query) { return 380 }
            if corpusPinyin.full.contains(query) { return 340 }
        }

        // Subsequence match on primary display name and primary Pinyin only (avoids false hits across metadata tokens).
        if let subseqScore = subsequenceMatchScore(query: query, target: pLower) {
            return subseqScore
        }
        if let primaryPinyin = computedPrimaryPinyin,
           primaryPinyin.full != pLower,
           let pinyinSubseq = subsequenceMatchScore(query: query, target: primaryPinyin.full) {
            return max(110, pinyinSubseq - 10)
        }
        return 0
    }

    /// Converts Chinese text into compact Pinyin full string and initials using CoreFoundation with bounded caching.
    public static func pinyinForms(for text: String) -> (full: String, initials: String) {
        if let cached = pinyinCache.withLock({ $0[text] }) {
            return cached
        }
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()

        let tokens = latin
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let full = tokens.joined()
        let initials = String(tokens.compactMap(\.first))
        let result = (full, initials)
        pinyinCache.withLock { cache in
            if cache.count >= pinyinCacheLimit {
                cache.removeAll(keepingCapacity: true)
            }
            cache[text] = result
        }
        return result
    }

    private static func subsequenceMatchScore(query: String, target: String) -> Int? {
        guard !query.isEmpty else { return nil }
        var qIndex = query.startIndex
        var consecutive = 0
        var bestConsecutive = 0

        for ch in target {
            if ch == query[qIndex] {
                consecutive += 1
                bestConsecutive = max(bestConsecutive, consecutive)
                qIndex = query.index(after: qIndex)
                if qIndex == query.endIndex {
                    return 120 + bestConsecutive * 15
                }
            } else {
                consecutive = 0
            }
        }
        return nil
    }
}
