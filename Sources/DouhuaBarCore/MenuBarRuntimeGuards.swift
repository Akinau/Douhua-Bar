import Foundation

/// Compact structural signature for an ordered menu bar window list (`WindowIDChangeDetector`).
public struct MenuBarWindowEntrySignature: Equatable, Sendable {
    public let windowID: UInt32
    public let roundedX: Int
    public let roundedWidth: Int

    public init(windowID: UInt32, roundedX: Int, roundedWidth: Int) {
        self.windowID = windowID
        self.roundedX = roundedX
        self.roundedWidth = roundedWidth
    }
}

/// Detects whether WindowServer's ordered menu bar window list changed since the last scan,
/// allowing background ticks to skip expensive cross-process AX scans when everything is static.
public struct WindowIDChangeDetector: Sendable {
    public private(set) var lastSignatures: [MenuBarWindowEntrySignature]?

    public init() {}

    public func hasChanged(comparedTo next: [MenuBarWindowEntrySignature]) -> Bool {
        guard let lastSignatures else { return true }
        return lastSignatures != next
    }

    public mutating func update(with next: [MenuBarWindowEntrySignature]) {
        lastSignatures = next
    }

    public mutating func invalidate() {
        lastSignatures = nil
    }
}

/// Monotonic generation guard (`GenerationGuardedCache` gate) preventing slow asynchronous
/// screenshot or scan callbacks from overwriting newer UI/engine state.
public struct GenerationGate: Sendable {
    public private(set) var currentGeneration: UInt64 = 0

    public init() {}

    @discardableResult
    public mutating func advance() -> UInt64 {
        currentGeneration &+= 1
        return currentGeneration
    }

    public func canCommit(generation: UInt64) -> Bool {
        generation == currentGeneration
    }
}

/// Mirrors Bartender 7's `GoldenGateCrowdingDebouncer` + `GoldenGateCrowdingMutationCooldown` +
/// `SpaceObserver` transition dampening to eliminate notch/overflow oscillation.
public struct CrowdingDebouncer: Sendable {
    public var debounceInterval: TimeInterval
    public var mutationCooldown: TimeInterval
    public var spaceTransitionCooldown: TimeInterval

    private var pendingProposal: Set<String>?
    private var pendingSince: Date?
    private var lastCommittedAt: Date = .distantPast
    private var suppressUntil: Date = .distantPast

    public init(
        debounceInterval: TimeInterval = 0.35,
        mutationCooldown: TimeInterval = 1.2,
        spaceTransitionCooldown: TimeInterval = 0.8
    ) {
        self.debounceInterval = debounceInterval
        self.mutationCooldown = mutationCooldown
        self.spaceTransitionCooldown = spaceTransitionCooldown
    }

    /// Suppresses automatic overflow mutations briefly when Spaces or fullscreen apps change.
    public mutating func recordExternalTransition(at now: Date = Date()) {
        suppressUntil = max(suppressUntil, now.addingTimeInterval(spaceTransitionCooldown))
        pendingProposal = nil
        pendingSince = nil
    }

    public mutating func resetPending() {
        pendingProposal = nil
        pendingSince = nil
    }

    /// Evaluates whether `proposedBundles` should replace `currentBundles` now.
    /// Returns a new target set only after the proposal stabilizes past debounce and cooldown windows.
    public mutating func evaluate(
        proposedBundles: Set<String>,
        currentBundles: Set<String>,
        now: Date = Date()
    ) -> Set<String>? {
        if proposedBundles == currentBundles {
            pendingProposal = nil
            pendingSince = nil
            return nil
        }

        if now < suppressUntil {
            return nil
        }

        if now.timeIntervalSince(lastCommittedAt) < mutationCooldown {
            return nil
        }

        if pendingProposal != proposedBundles {
            pendingProposal = proposedBundles
            pendingSince = now
            return nil
        }

        guard let pendingSince,
              now.timeIntervalSince(pendingSince) >= debounceInterval else {
            return nil
        }

        pendingProposal = nil
        self.pendingSince = nil
        lastCommittedAt = now
        return proposedBundles
    }
}

/// Tracks consecutive AX timeouts or move failures per process and applies exponential backoff
/// (`10s -> 30s -> 60s`) so a single hung third-party app never stalls menu bar scans or reorders.
public struct ProcessResponsivenessLedger: Sendable {
    public struct Entry: Equatable, Sendable {
        public var failureCount: Int = 0
        public var backoffUntil: Date = .distantPast
    }

    public var maxFailuresBeforeBackoff: Int
    public var backoffScheduleSeconds: [TimeInterval]
    private var entries: [Int32: Entry] = [:]

    public init(
        maxFailuresBeforeBackoff: Int = 3,
        backoffScheduleSeconds: [TimeInterval] = [10, 30, 60]
    ) {
        self.maxFailuresBeforeBackoff = max(1, maxFailuresBeforeBackoff)
        self.backoffScheduleSeconds = backoffScheduleSeconds.isEmpty ? [10, 30, 60] : backoffScheduleSeconds
    }

    public func isInBackoff(pid: Int32, now: Date = Date()) -> Bool {
        guard let entry = entries[pid] else { return false }
        return now < entry.backoffUntil
    }

    public mutating func recordFailure(pid: Int32, now: Date = Date()) {
        guard pid > 0 else { return }
        var entry = entries[pid] ?? Entry()
        entry.failureCount += 1
        if entry.failureCount >= maxFailuresBeforeBackoff {
            let tierIndex = min(
                entry.failureCount - maxFailuresBeforeBackoff,
                backoffScheduleSeconds.count - 1
            )
            entry.backoffUntil = now.addingTimeInterval(backoffScheduleSeconds[tierIndex])
        }
        entries[pid] = entry
    }

    public mutating func recordSuccess(pid: Int32) {
        entries.removeValue(forKey: pid)
    }

    public mutating func prune(keepingLivePIDs livePIDs: Set<Int32>) {
        entries = entries.filter { livePIDs.contains($0.key) }
    }

    public func failureCount(for pid: Int32) -> Int {
        entries[pid]?.failureCount ?? 0
    }
}

/// Remembers real observed pixel widths of menu bar items per display key so overflow checks
/// and inline-to-floating fallback match actual screen crowding instead of fixed guesses.
public struct CrowdingLaneLedger: Codable, Equatable, Sendable {
    public var widthsByDisplay: [String: [String: Double]]

    public init(widthsByDisplay: [String: [String: Double]] = [:]) {
        self.widthsByDisplay = widthsByDisplay
    }

    public mutating func recordWidth(_ width: Double, canonicalID: String, displayKey: String) {
        guard width.isFinite, width >= 8.0, width <= 420.0, !canonicalID.isEmpty, !displayKey.isEmpty else {
            return
        }
        let rounded = (width * 2.0).rounded() / 2.0
        widthsByDisplay[displayKey, default: [:]][canonicalID] = rounded
    }

    public func width(for canonicalID: String, displayKey: String) -> Double? {
        if let exact = widthsByDisplay[displayKey]?[canonicalID] {
            return exact
        }
        for (_, table) in widthsByDisplay {
            if let fallback = table[canonicalID] {
                return fallback
            }
        }
        return nil
    }

    public func estimatedTotalWidth(
        for canonicalIDs: [String],
        displayKey: String,
        spacing: Double = 6.0,
        defaultItemWidth: Double = 30.0
    ) -> Double {
        guard !canonicalIDs.isEmpty else { return 0.0 }
        let itemsTotal = canonicalIDs.reduce(0.0) { acc, cid in
            acc + (width(for: cid, displayKey: displayKey) ?? defaultItemWidth)
        }
        let gapsTotal = Double(max(0, canonicalIDs.count - 1)) * max(0.0, spacing)
        return itemsTotal + gapsTotal
    }
}

/// Computes downsampled 16x16 RGBA pixel change percentage for visual badge / red-dot update detection.
public enum GlyphPixelDiffDetector {
    public static let sampleDimension = 16
    public static let expectedByteCount = sampleDimension * sampleDimension * 4

    public static func differencePercent(
        previousRGBA16x16: [UInt8],
        currentRGBA16x16: [UInt8],
        perChannelTolerance: Int = 18
    ) -> Double {
        guard previousRGBA16x16.count == expectedByteCount,
              currentRGBA16x16.count == expectedByteCount else {
            return 0.0
        }
        let tolerance = max(1, perChannelTolerance)
        var changedPixels = 0
        let totalPixels = sampleDimension * sampleDimension
        var i = 0
        while i < expectedByteCount {
            let dr = abs(Int(previousRGBA16x16[i]) - Int(currentRGBA16x16[i]))
            let dg = abs(Int(previousRGBA16x16[i + 1]) - Int(currentRGBA16x16[i + 1]))
            let db = abs(Int(previousRGBA16x16[i + 2]) - Int(currentRGBA16x16[i + 2]))
            let da = abs(Int(previousRGBA16x16[i + 3]) - Int(currentRGBA16x16[i + 3]))
            if dr > tolerance || dg > tolerance || db > tolerance || da > tolerance {
                changedPixels += 1
            }
            i += 4
        }
        return (Double(changedPixels) / Double(totalPixels)) * 100.0
    }
}
