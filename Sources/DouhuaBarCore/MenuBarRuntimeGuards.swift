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

        // Clearing all overflow bundles (for example after user expands/organizes) bypasses waiting.
        if proposedBundles.isEmpty {
            pendingProposal = nil
            pendingSince = nil
            lastCommittedAt = now
            return proposedBundles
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
