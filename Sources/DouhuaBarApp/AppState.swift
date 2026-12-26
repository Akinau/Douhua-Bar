import AppKit
import SwiftUI
import Observation
import DouhuaBarCore

enum PermissionTargetKind: String, CaseIterable, Identifiable {
    case accessibility
    case screenRecording

    var id: String { rawValue }
}

@MainActor
@Observable
final class AppState {
    var settings: DouhuaBarSettings
    var items: [MenuBarItemSnapshot] = []
    var displayMode: SeparatorDisplayMode = .hiddenExpandedInline
    var isFloatingBarVisible: Bool = false
    var isCommandBarVisible: Bool = false
    var isFocusModeActive: Bool = false
    var isOverflowCollapsed: Bool = false
    var isAccessibilityGranted: Bool = false
    var isScreenRecordingGranted: Bool = false
    var isLaunchAtLoginEnabled: Bool = false
    var disabledSystemItems: [DisabledSystemItemInfo] = []
    var subMenuNodes: [SubMenuActionNode] = []
    var hygieneMetrics: [ProcessHygieneMetrics] = []
    var spacingPreset: MenuBarSpacingPreset = .systemDefault
    var hasMenuBarPlistAccess: Bool = false
    var trailingPreferredPositionsCount: Int = 0
    var snapshots: [ConfigSnapshotMeta] = []
    var currentSystemContext: SystemContextSnapshot = SystemContextSnapshot()
    var statusBannerMessage: String?
    var isReordering: Bool = false
    var lastScanDate: Date?
    var snapshotRevision: UInt64 = 0
    var isMenuBarDark: Bool = false
    var isNativeHidingAvailable: Bool = NativeAssessmentHidingService.isAvailable
    var isNativeHidingCurrentlyActive: Bool = false
    var nativeHidingConcealedCount: Int = 0
    var nativeHidingLastError: String?
    var hasControlCenterPlistAccess: Bool = false
    var isControlCenterHidingActive: Bool = false
    var controlCenterConcealedCount: Int = 0
    var controlCenterUnmatchedBundles: [String] = []
    var controlCenterLastError: String?
    var isSystemOverflowDetected: Bool = false
    var automaticOverflowBundleIDs: Set<String> = []
    var isExportingDiagnostics: Bool = false
    var diagnosticCaptureStatus: DiagnosticCaptureStatus = DiagnosticRecorder.shared.currentStatus()

    var l10n: L10n {
        L10n(language: settings.language)
    }

    var effectiveHidingEngine: MacOS27HidingEngine {
        switch settings.hidingEngine {
        case .controlCenterNative:
            if hasControlCenterPlistAccess
                && controlCenterVisibilityService.lastErrorDescription == nil {
                return .controlCenterNative
            }
            return NativeAssessmentHidingService.isAvailable ? .assessmentMode : .classicSpacer
        case .assessmentMode:
            return NativeAssessmentHidingService.isAvailable ? .assessmentMode : .classicSpacer
        case .classicSpacer:
            return .classicSpacer
        }
    }

    private var shouldSeparatorUseNativeHiding: Bool {
        guard displayMode != .allExpandedForOrganizing,
              settings.hidingEngine != .classicSpacer else {
            return false
        }
        switch settings.hidingEngine {
        case .controlCenterNative:
            if hasControlCenterPlistAccess && controlCenterVisibilityService.lastErrorDescription == nil {
                return true
            }
            return nativeHidingService.isAssertionActive
                || (NativeAssessmentHidingService.isAvailable && nativeHidingService.lastErrorDescription == nil)
        case .assessmentMode:
            return NativeAssessmentHidingService.isAvailable && nativeHidingService.lastErrorDescription == nil
        case .classicSpacer:
            return false
        }
    }

    private var automationMonitorRequirements: (needsBattery: Bool, needsMic: Bool, needsScreenSharing: Bool, needsWiFiSSID: Bool, needsTimeSchedule: Bool) {
        var needsBattery = false
        var needsMic = false
        var needsScreenSharing = false
        var needsWiFiSSID = false
        var needsTimeSchedule = false
        for trigger in settings.triggers where trigger.isEnabled {
            switch trigger.condition {
            case .batteryPower, .acPower, .batteryBelow:
                needsBattery = true
            case .microphoneActive:
                needsMic = true
            case .screenSharingActive:
                needsScreenSharing = true
            case .wifiSSID:
                needsWiFiSSID = true
            case .timeSchedule:
                needsTimeSchedule = true
            default:
                break
            }
        }
        return (needsBattery, needsMic, needsScreenSharing, needsWiFiSSID, needsTimeSchedule)
    }

    let store: PersistenceStore
    let launchAtLogin = LaunchAtLoginService()
    let systemMenuBarPrefs = SystemMenuBarPreferencesService()
    let separatorEngine = StatusBarSeparatorEngine()
    let catalogService = MenuBarCatalogService()
    let reorderService = MenuBarReorderService()
    let hotkeyManager = GlobalHotkeyManager()
    let systemMonitor = SystemMonitorService()
    let appearanceOverlay = MenuBarAppearanceOverlayController()
    let subMenuIndexer = AXSubMenuIndexer()
    let hygieneService = ProcessHygieneService()
    let toppingsService = ToppingsService()
    let nativeHidingService = NativeAssessmentHidingService()
    let controlCenterVisibilityService = ControlCenterVisibilityService()

    var onRequestShowFloatingBar: (() -> Void)?
    var pendingFloatingBarGroupFilterID: UUID?
    var pendingFloatingBarAnchorRect: NSRect?
    var pendingFloatingBarOpenedFromSubBar: Bool = false
    var activePinnedSubBarGroupID: UUID?
    var isWiFiLocationAuthorized: Bool = false
    var isWiFiLocationDenied: Bool = false
    var onRequestHideFloatingBar: (() -> Void)?
    var onRequestHideFloatingBarImmediately: (() -> Void)?
    var onRequestToggleCommandBar: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onRequestOpenOnboarding: (() -> Void)?
    var onRequestCloseManagementWindows: (() -> Void)?
    var onRequestShowPermissionHUD: ((PermissionTargetKind) -> Void)?
    var onRequestSyncToppingsIsland: (() -> Void)?
    var onRequestPresentToppingNotification: ((AgentStatusEntry) -> Void)?
    var onRequestDismissToppingNotification: ((String?) -> Void)?
    var onRequestSyncFloatingBarAppearance: (() -> Void)?
    var isPointerInsideFloatingBarProvider: (() -> Bool)?

    private var autoCollapseTask: Task<Void, Never>?
    private var inlineOutsideClickMonitor: Any?
    private var showForUpdatesTask: Task<Void, Never>?
    private var showForUpdatesNativeLease: UUID?
    private var showForUpdatesCCLease: UUID?
    private var showForUpdatesNativeBundleLeases: [UUID] = []
    private var showForUpdatesCCBundleLeases: [UUID] = []
    private var showForUpdatesGeneration: UInt64 = 0
    private struct TriggerSavedState {
        var activationSeq: UInt64
        var appliedAction: TriggerAction
        var previousProfileID: UUID
        var previousDisplayMode: SeparatorDisplayMode
        var wasFloatingBarVisible: Bool
    }
    private var triggerSavedStates: [UUID: TriggerSavedState] = [:]
    private var nextTriggerActivationSeq: UInt64 = 1
    private var didAutoExpandForBigScreen: Bool = false
    private var crowdingLaneLedger: CrowdingLaneLedger = CrowdingLaneLedger()
    private var crowdingLaneLedgerSaveTask: Task<Void, Never>?
    private let crowdingLaneLedgerDefaultsKey = "DouhuaBar.CrowdingLaneLedger"
    var failedItemHotkeyIDs: Set<String> = []
    private var lastSystemModulesRefreshAt: Date = .distantPast
    var managedSystemModules: [(info: DisabledSystemItemInfo, isVisible: Bool)] = []
    private var postTransitionSnapshotTask: Task<Void, Never>?
    private var saveDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var runtimeItemClickCounts: [String: Int] = [:]
    @ObservationIgnored private var clickCountsPersistTask: Task<Void, Never>?
    @ObservationIgnored private var lastAppliedSettings: DouhuaBarSettings?
    private var appDidBecomeActiveObserver: NSObjectProtocol?
    private var backgroundScanTask: Task<Void, Never>?
    private var windowChangeDebounceTask: Task<Void, Never>?
    private var launchProbeTasksByPID: [Int32: (id: UUID, task: Task<Void, Never>)] = [:]
    private var pendingShowForUpdatesItems: [MenuBarItemSnapshot] = []
    private let topologyDiskQueue = DispatchQueue(label: "com.douhuabar.topology.disk", qos: .utility)
    var isFloatingBarOpenedByShowForUpdates: Bool = false
    var includeRawMenuTitlesInDiagnostics: Bool = false
    private var signalSources: [DispatchSourceSignal] = []
    private var lastKnownItemsByCanonicalKey: [String: MenuBarItemSnapshot] = [:]
    private var lastEvaluatedContext: SystemContextSnapshot?
    private(set) var isSettingsWindowOpen: Bool = false
    private var isSettingsMenuBarPreviewActive: Bool = true
    var isSettingsWindowVisiblyOnScreenProvider: (() -> Bool)?
    private(set) var isOnboardingWindowOpen: Bool = false
    private var isHidingApplicationMenus: Bool = false
    var isTemporarilyActivatingItem: Bool = false
    var isBootstrappingHiddenGlyphs: Bool = false
    var isProbingSystemOverflow: Bool = false
    var isProbingSystemFocus: Bool = false
    private var lastSystemOverflowProbeAt: Date = .distantPast
    var isExplicitQuitRequested: Bool = false
    private var preFocusMode: SeparatorDisplayMode?
    private var preOverflowMode: SeparatorDisplayMode?
    private var lastExplicitExpandAt: Date = .distantPast
    private var recentlyLaunchedBundleIDs: [String: Date] = [:]
    private var activationTempConcealBundleIDs: Set<String> = []
    private var activeActivationTask: Task<Void, Never>?
    private var activationGeneration: UInt64 = 0
    private var activeActivationRestoreTask: Task<Void, Never>?
    private var activeActivationRevealLease: UUID?
    private var activeActivationExtraRevealLeases: [UUID] = []
    private var activeActivationCCRevealLease: UUID?
    private var activeActivationSuspensionLease: UUID?
    private var activeActivationClassicRelease: (@MainActor () -> Void)?
    private var activeActivationUsedSoloPeek: Bool = false
    private var activeActivationHidAppMenus: Bool = false
    private var activeActivationToggledOverflow: Bool = false
    private var hiddenGlyphBootstrapTask: Task<Void, Never>?
    private var runtimeAllowlistRevealFailureCounts: [String: Int] = [:]
    private var attemptedCompatBootstrapBundlesThisSession: Set<String> = []
    var lastObservedSystemFocusActive: Bool = false
    var lastObservedFocusGlyph: NSImage?
    var lastObservedFocusTitle: String = ""
    var lastObservedFocusFallbackSymbol: String = "moon.fill"
    private var lastFocusBannerProbeAt: Date = .distantPast
    private var sawFocusBannerPreviously: Bool = false
    private var dndStateObservers: [NSObjectProtocol] = []
    private var lastHeavyPermissionsRefreshAt: Date = .distantPast
    private var hasRefreshedHiddenGlyphsThisSession: Bool = false
    var focusMirrorSuspendTask: Task<Void, Never>?
    var delayedFocusOffVerificationTask: Task<Void, Never>?
    var lastExplicitFocusDeactivatedAt: Date = .distantPast
    private var lastConcealmentDriftHealAtByBundle: [String: Date] = [:]
    private var concealmentTransitionGraceUntilByBundleLower: [String: Date] = [:]
    private var pendingLaunchGlyphCaptureUntilByBundleLower: [String: Date] = [:]
    private var attemptedDriftHealBundlesForCurrentCycle: Set<String> = []
    private var lastConcealedSetForDriftCycle: Set<String> = []
    private var isRefreshingCatalog: Bool = false
    private var refreshWaiters: [CheckedContinuation<Void, Never>] = []
    private var reorderTail: Task<Void, Never>?
    private var didShutdown = false
    var isConfirmingURLAction = false
    private var pendingLoadFailureMessage: String?
    var failedHotkeySlots: Set<HotkeySlot> = []
    private var pendingRefreshNeedsSnapshots: Bool = false
    private var pendingRefreshIsExplicit: Bool = false
    private var bootstrapAttemptCountsByBundleLower: [String: Int] = [:]
    private var windowChangeDetector = WindowIDChangeDetector()
    private var lastFallbackIdleScanSignature: String? = nil
    private var lastFallbackIdleScanAt: Date = .distantPast
    private var fallbackIdleScanInvalidated: Bool = true
    private var crowdingDebouncer = CrowdingDebouncer()
    private var persistedTopologyByBundleLower: [String: [PersistedStatusItemTemplate]] = [:]
    private var lastSavedTopology: [String: [PersistedStatusItemTemplate]] = [:]
    private var lastDiagScanSignature: String = ""

    var hasActiveMenuBarTransition: Bool {
        isReordering
            || isTemporarilyActivatingItem
            || isBootstrappingHiddenGlyphs
            || isProbingSystemFocus
            || isProbingSystemOverflow
    }

    var platformStrategy: MenuBarPlatformStrategy {
        MenuBarPlatformStrategy.resolve(
            osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            isMenuBarClientCoreAvailable: NativeAssessmentHidingService.isAvailable
        )
    }

    var isAnySnapshotUIOpen: Bool {
        isSettingsWindowOpen || isFloatingBarVisible || isCommandBarVisible
    }

    /// True only when a UI surface displaying live menu bar snapshots is actually visible on screen
    /// (Menu Bar preview tab in a visible, non-occluded Settings window, or Floating Bar).
    private var isLivePreviewVisiblyOpen: Bool {
        let settingsPreviewVisible = isSettingsWindowOpen
            && isSettingsMenuBarPreviewActive
            && (isSettingsWindowVisiblyOnScreenProvider?() ?? true)
        return settingsPreviewVisible || isFloatingBarVisible
    }

    private var hasActiveTemporaryActivationSession: Bool {
        isTemporarilyActivatingItem
            || activeActivationRestoreTask != nil
            || activeActivationCCRevealLease != nil
            || activeActivationRevealLease != nil
            || activeActivationSuspensionLease != nil
            || activeActivationClassicRelease != nil
            || activeActivationUsedSoloPeek
    }

    init(store: PersistenceStore = PersistenceStore()) {
        self.store = store
        let loaded = store.loadWithRecovery()
        self.settings = loaded.settings
        self.catalogService.currentL10n = L10n(language: self.settings.language)
        self.catalogService.onDiskCacheHydrated = { [weak self] in
            self?.lastScanDate = Date()
        }
        self.catalogService.onSnapshotsUpdated = { [weak self] in
            self?.snapshotRevision &+= 1
        }
        DiagnosticRecorder.shared.setEnabled(self.settings.diagnosticCaptureEnabled)
        self.diagnosticCaptureStatus = DiagnosticRecorder.shared.currentStatus()
        self.isLaunchAtLoginEnabled = launchAtLogin.isEnabled
        self.persistedTopologyByBundleLower = store.loadKnownTopology()
        self.lastSavedTopology = self.persistedTopologyByBundleLower
        if let ledgerData = UserDefaults.standard.data(forKey: crowdingLaneLedgerDefaultsKey),
           let decodedLedger = try? JSONDecoder().decode(CrowdingLaneLedger.self, from: ledgerData) {
            self.crowdingLaneLedger = decodedLedger
        }
        migrateLegacyVolatileKeysIfNeeded()
        self.runtimeItemClickCounts = self.settings.itemClickCounts
        DiagnosticRecorder.shared.record(
            .lifecycle,
            "AppState initialized",
            metadata: [
                "engine": self.settings.hidingEngine.rawValue,
                "startCollapsed": "\(self.settings.startCollapsedOnLaunch)",
                "topologyBundles": "\(self.persistedTopologyByBundleLower.count)"
            ]
        )
        if loaded.failed {
            pendingLoadFailureMessage = l10n.configCorrupt(loaded.backupURL?.lastPathComponent)
        }
    }

    private func isBundleCurrentlyConcealed(_ bundleID: String) -> Bool {
        nativeHidingService.isBundleConcealed(bundleID)
            || controlCenterVisibilityService.isBundleConcealed(bundleID)
    }

    private func recordObservedTopology(
        from observedItems: [MenuBarItemSnapshot],
        authoritativeForUnconcealedBundles: Bool
    ) {
        var grouped: [String: [PersistedStatusItemTemplate]] = [:]
        var seenKeysByBundle: [String: Set<String>] = [:]
        for item in observedItems {
            let bidLower = item.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cid = item.key.canonicalID
            guard !item.isSystemItem,
                  !bidLower.isEmpty,
                  !bidLower.hasPrefix("com.apple."),
                  !bidLower.hasPrefix("pid."),
                  bidLower != "com.douhuabar.app",
                  !MenuBarIdentityReconciler.isMultiInstanceCanonicalID(cid),
                  MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: cid) == nil else {
                continue
            }
            if seenKeysByBundle[bidLower, default: []].insert(cid).inserted {
                grouped[bidLower, default: []].append(
                    PersistedStatusItemTemplate(
                        key: item.key,
                        displayName: item.displayName,
                        ownerName: item.ownerName,
                        bundleIdentifier: item.bundleIdentifier,
                        isMovable: item.isMovable
                    )
                )
            }
        }

        for (bidLower, templates) in grouped where !templates.isEmpty {
            let sampleBid = templates[0].bundleIdentifier
            if authoritativeForUnconcealedBundles
                && !isBundleCurrentlyConcealed(sampleBid)
                && !catalogService.lastScanSawOverflowIndicator {
                persistedTopologyByBundleLower[bidLower] = templates
            } else {
                var merged = persistedTopologyByBundleLower[bidLower] ?? []
                for tpl in templates {
                    if let existingIdx = merged.firstIndex(where: { $0.key.canonicalID == tpl.key.canonicalID }) {
                        merged[existingIdx].displayName = tpl.displayName
                        merged[existingIdx].isMovable = tpl.isMovable
                    } else {
                        merged.append(tpl)
                    }
                }
                persistedTopologyByBundleLower[bidLower] = merged
            }
        }

        if persistedTopologyByBundleLower != lastSavedTopology {
            lastSavedTopology = persistedTopologyByBundleLower
            let snapshot = persistedTopologyByBundleLower
            let storeRef = store
            topologyDiskQueue.async {
                storeRef.saveKnownTopology(snapshot)
            }
        }
    }

    func start() {
        launchAtLogin.reconcileFallbackPlistPathIfNeeded()
        toppingsService.currentL10n = l10n
        refreshPermissions(force: true)

        separatorEngine.onMainToggleLeftClick = { [weak self] optionPressed in
            self?.handleMainToggleClick(optionPressed: optionPressed)
        }
        separatorEngine.onMainToggleCrowdedOffscreen = { [weak self] in
            guard let self,
                  !self.settings.hideMainStatusIcon,
                  self.effectiveHidingEngine != .classicSpacer else { return }
            self.recomputeAutomaticOverflowIfNeeded(expectedIncomingWidth: 48, forceImmediateCommit: true)
            self.syncNativeHidingIfNeeded()
        }
        separatorEngine.onToggleHiddenInline = { [weak self] in
            self?.toggleInlineHiddenSection()
        }
        separatorEngine.onOpenFloatingBar = { [weak self] in
            self?.toggleFloatingBar()
        }
        separatorEngine.onOpenCommandBar = { [weak self] in
            self?.onRequestToggleCommandBar?()
        }
        separatorEngine.onToggleFocusMode = { [weak self] in
            self?.toggleFocusMode()
        }
        separatorEngine.onOpenSettings = { [weak self] in
            self?.onRequestOpenSettings?()
        }
        separatorEngine.onOpenPermissionHUD = { [weak self] in
            self?.onRequestShowPermissionHUD?(.accessibility)
        }
        separatorEngine.onSwitchProfile = { [weak self] profileId in
            self?.switchProfile(to: profileId)
        }
        separatorEngine.onSelectLanguage = { [weak self] lang in
            self?.setLanguage(lang)
        }
        separatorEngine.onResetMenuBar = { [weak self] in
            self?.resetMenuBarVisibility()
        }
        separatorEngine.onQuitRequested = { [weak self] in
            self?.requestExplicitQuit()
        }
        separatorEngine.quickManageItemsProvider = { [weak self] in
            guard let self else { return [] }
            return self.quickManageThirdPartyItems.map { item in
                (item: item, icon: self.icon(for: item))
            }
        }
        separatorEngine.onQuickToggleItem = { [weak self] item in
            self?.toggleQuickHide(for: item)
        }
        separatorEngine.newItemsDefaultSectionProvider = { [weak self] in
            self?.settings.newItemsDefaultSection ?? .alwaysShown
        }
        separatorEngine.onSetNewItemsDefaultSection = { [weak self] sec in
            self?.setNewItemsDefaultSection(sec)
        }
        separatorEngine.hidingEngineProvider = { [weak self] in
            self?.settings.hidingEngine ?? .assessmentMode
        }
        separatorEngine.onSelectHidingEngine = { [weak self] engine in
            self?.setHidingEngine(engine, promptIfNeeded: true, attachedTo: NSApp.keyWindow)
        }
        controlCenterVisibilityService.onNeedReconcile = { [weak self] in
            self?.syncNativeHidingIfNeeded()
        }
        separatorEngine.onFocusMirrorClick = { [weak self] in
            self?.handleFocusMirrorClicked()
        }
        separatorEngine.onPinnedGroupClicked = { [weak self] groupID, anchorRect in
            guard let self else { return }
            if self.isFloatingBarVisible && self.activePinnedSubBarGroupID == groupID {
                self.activePinnedSubBarGroupID = nil
                self.pendingFloatingBarGroupFilterID = nil
                self.pendingFloatingBarAnchorRect = nil
                self.pendingFloatingBarOpenedFromSubBar = false
                self.onRequestHideFloatingBar?()
                self.isFloatingBarVisible = false
            } else {
                self.isFloatingBarOpenedByShowForUpdates = false
                self.activePinnedSubBarGroupID = groupID
                self.pendingFloatingBarGroupFilterID = groupID
                self.pendingFloatingBarAnchorRect = anchorRect
                self.pendingFloatingBarOpenedFromSubBar = true
                self.isFloatingBarVisible = true
                self.onRequestShowFloatingBar?()
                self.scheduleAutoCollapseIfNeeded()
            }
        }
        separatorEngine.onMenuBarAppearanceChanged = { [weak self] isDark in
            guard let self else { return }
            if self.isMenuBarDark != isDark {
                self.isMenuBarDark = isDark
            }
            self.onRequestSyncFloatingBarAppearance?()
        }

        nativeHidingService.clockFramesProvider = { [weak self] in
            guard let self else { return [] }
            let observed = self.catalogService.lastObservedClockFrames
            if !observed.isEmpty {
                return observed
            }
            return self.items
                .filter { $0.key.axIdentifier == "ControlCenter.Clock" && !$0.isOffscreen && $0.bounds.width > 4 }
                .map(\.bounds.cgRect)
        }
        nativeHidingService.controlCenterFramesProvider = { [weak self] in
            guard let self else { return [] }
            let observed = self.catalogService.lastObservedControlCenterFrames
            if !observed.isEmpty {
                return observed
            }
            return self.items
                .filter {
                    $0.bundleIdentifier == "com.apple.controlcenter"
                        && ($0.key.axIdentifier.localizedCaseInsensitiveContains("bento")
                            || $0.key.axIdentifier.localizedCaseInsensitiveContains("controlcenter"))
                        && !$0.isOffscreen
                        && $0.bounds.width > 4
                }
                .map(\.bounds.cgRect)
        }
        nativeHidingService.onBeforeEndGlobalSuspension = { [weak self] in
            guard let self else { return }
            if self.catalogService.hasAccessibilityPermission(prompt: false) {
                if let focusState = self.catalogService.readSystemFocusAXState() {
                    let nextTitle = !focusState.title.isEmpty ? focusState.title : focusState.description
                    if nextTitle != self.lastObservedFocusTitle {
                        self.lastObservedFocusGlyph = nil
                    }
                    self.lastObservedSystemFocusActive = true
                    self.lastObservedFocusTitle = nextTitle
                    self.lastObservedFocusFallbackSymbol = SystemFocusIconResolver.fallbackSymbolName(
                        title: focusState.title,
                        description: focusState.description
                    )
                    self.scheduleDelayedFocusOffVerificationIfNeeded()
                } else {
                    self.delayedFocusOffVerificationTask?.cancel()
                    self.lastObservedSystemFocusActive = false
                    self.lastObservedFocusTitle = ""
                    self.lastObservedFocusGlyph = nil
                    self.lastObservedFocusFallbackSymbol = "moon.fill"
                }
                self.syncFocusMirrorVisibility()
            }
        }
        nativeHidingService.onSystemFocusStateMayHaveChanged = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.probeSystemFocusStateAfterControlCenterInteraction()
            }
        }
        nativeHidingService.onNeedReconcile = { [weak self] in
            self?.syncNativeHidingIfNeeded()
        }
        nativeHidingService.onStateChanged = { [weak self] in
            guard let self else { return }
            self.isNativeHidingCurrentlyActive = self.nativeHidingService.isAssertionActive
            self.nativeHidingConcealedCount = self.nativeHidingService.activeConcealedBundleIDs.count
            self.nativeHidingLastError = self.nativeHidingService.lastErrorDescription
            self.syncFocusMirrorVisibility()
            let shouldUseNative = self.shouldSeparatorUseNativeHiding
            if self.separatorEngine.isNativeHidingActive != shouldUseNative
                && !self.isReordering
                && !self.isTemporarilyActivatingItem
                && !self.isBootstrappingHiddenGlyphs {
                self.separatorEngine.isNativeHidingActive = shouldUseNative
                if self.displayMode == .collapsed || self.displayMode == .hiddenExpandedInline {
                    self.separatorEngine.applyMode(self.displayMode)
                }
            }
        }

        toppingsService.onLiveNotificationArrived = { [weak self] entry in
            self?.onRequestPresentToppingNotification?(entry)
        }
        toppingsService.onLiveNotificationDismissed = { [weak self] id in
            self?.onRequestDismissToppingNotification?(id)
        }

        separatorEngine.isNativeHidingActive = (effectiveHidingEngine != .classicSpacer)
        separatorEngine.start(with: settings)
        isMenuBarDark = separatorEngine.currentMenuBarIsDark()
        if effectiveHidingEngine != .controlCenterNative
            && controlCenterVisibilityService.hasPendingRecoveryJournal
            && controlCenterVisibilityService.hasControlCenterPlistAccess {
            controlCenterVisibilityService.restoreAllAndDeactivate(
                menuBarPrefs: systemMenuBarPrefs
            )
        }
        displayMode = (settings.hasCompletedOnboarding && settings.startCollapsedOnLaunch) ? .collapsed : .hiddenExpandedInline
        let launchFocusState = catalogService.hasAccessibilityPermission(prompt: false)
            ? catalogService.readSystemFocusAXState()
            : nil
        if let launchFocusState {
            lastObservedSystemFocusActive = true
            lastObservedFocusTitle = !launchFocusState.title.isEmpty ? launchFocusState.title : launchFocusState.description
            lastObservedFocusFallbackSymbol = SystemFocusIconResolver.fallbackSymbolName(
                title: launchFocusState.title,
                description: launchFocusState.description
            )
            if (effectiveHidingEngine == .assessmentMode || nativeHidingService.isAssertionActive || isAnySnapshotUIOpen)
                && lastObservedFocusGlyph == nil
                && settings.enableScreenCaptureSnapshots
                && isScreenRecordingGranted {
                let focusFrame = launchFocusState.frame
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.lastObservedFocusGlyph = await self.catalogService.captureSystemFocusGlyph(frame: focusFrame)
                    self.syncNativeHidingIfNeeded()
                    self.syncFocusMirrorVisibility()
                }
            } else {
                syncNativeHidingIfNeeded()
            }
        } else {
            syncNativeHidingIfNeeded()
        }
        if displayMode == .hiddenExpandedInline {
            scheduleAutoCollapseIfNeeded()
        }
        toppingsService.syncEnabledToppings(settings.enabledToppings)
        onRequestSyncToppingsIsland?()
        snapshots = store.listSnapshots()
        installCrashSafeSignalRestorers()

        for name in ["com.apple.donotdisturb.state.changed", "com.apple.notificationcenterui.dndprefs_changed"] {
            let obs = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let explicitActive = notification.userInfo?["active"] as? Bool
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    DiagnosticRecorder.shared.record(
                        .focus,
                        "Distributed Focus notification received",
                        metadata: [
                            "name": name,
                            "explicitActive": explicitActive.map { "\($0)" } ?? "nil",
                            "assertionActive": "\(self.nativeHidingService.isAssertionActive)"
                        ]
                    )
                    self.catalogService.invalidateFocusSnapshots()
                    if let explicitActive {
                        self.lastObservedSystemFocusActive = explicitActive
                        if !explicitActive {
                            self.lastExplicitFocusDeactivatedAt = Date()
                            self.delayedFocusOffVerificationTask?.cancel()
                            self.lastObservedFocusTitle = ""
                            self.lastObservedFocusGlyph = nil
                            self.lastObservedFocusFallbackSymbol = "moon.fill"
                            self.syncFocusMirrorVisibility()
                            if !self.nativeHidingService.isAssertionActive {
                                self.delayedFocusOffVerificationTask = Task { @MainActor [weak self] in
                                    for delaySeconds in [5.2, 1.3] {
                                        try? await Task.sleep(for: .seconds(delaySeconds))
                                        guard !Task.isCancelled, let self else { return }
                                        self.invalidateCatalogScanDetectors()
                                        self.catalogService.invalidateFocusSnapshots()
                                        await self.refreshCatalog(captureSnapshots: false)
                                    }
                                }
                            }
                        } else {
                            self.lastExplicitFocusDeactivatedAt = .distantPast
                            self.syncFocusMirrorVisibility()
                            if self.nativeHidingService.isAssertionActive {
                                await self.probeSystemFocusStateAfterControlCenterInteraction(scheduleFollowUpIfActive: false)
                            } else {
                                try? await Task.sleep(for: .milliseconds(250))
                                guard !Task.isCancelled else { return }
                                await self.captureAndRecordFocusStateFromAX()
                                await self.refreshCatalog(captureSnapshots: self.isAnySnapshotUIOpen)
                            }
                        }
                    } else if self.nativeHidingService.isAssertionActive {
                        try? await Task.sleep(for: .milliseconds(250))
                        await self.probeSystemFocusStateAfterControlCenterInteraction(scheduleFollowUpIfActive: true)
                    } else {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled else { return }
                        let prevFocusActive = self.lastObservedSystemFocusActive
                        let prevFocusTitle = self.lastObservedFocusTitle
                        await self.captureAndRecordFocusStateFromAX()
                        if self.isAnySnapshotUIOpen
                            || self.lastObservedSystemFocusActive != prevFocusActive
                            || self.lastObservedFocusTitle != prevFocusTitle {
                            await self.refreshCatalog(captureSnapshots: self.isAnySnapshotUIOpen)
                        }
                    }
                }
            }
            dndStateObservers.append(obs)
        }

        registerHotkeys()

        systemMonitor.mainToggleFrameProvider = { [weak self] in
            self?.separatorEngine.mainToggleItem?.button?.window?.frame
        }

        systemMonitor.onContextChanged = { [weak self] newContext in
            self?.handleContextChanged(newContext)
        }
        systemMonitor.onMenuBarOwningAppLayoutSettled = { [weak self] in
            guard let self else { return }
            self.catalogService.invalidateFrontmostAppMenuCache()
            let b = self.separatorEngine.currentBoundaries()
            self.evaluateOverflowProtectionIfNeeded(boundaries: b)
            self.updateMenuBarStylingOverlay(boundaries: b)
        }
        systemMonitor.onWakeOrSpaceChanged = { [weak self] in
            guard let self else { return }
            self.crowdingDebouncer.recordExternalTransition()
            self.invalidateCatalogScanDetectors()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                await self.refreshCatalog(captureSnapshots: self.isSettingsWindowOpen || self.isFloatingBarVisible)
            }
        }
        systemMonitor.onMenuBarHoverTriggered = { [weak self] _ in
            self?.handleHoverTrigger()
        }
        systemMonitor.onMenuBarScrollTriggered = { [weak self] deltaY, _ in
            self?.handleScrollTrigger(deltaY: deltaY)
        }
        systemMonitor.onMenuBarOptionRightClick = { [weak self] loc in
            self?.handleOptionRightClickOnMenuBar(at: loc)
        }
        systemMonitor.onMenuBarLeftClick = { [weak self] loc, clickCount in
            self?.handleMenuBarEmptyAreaLeftClick(at: loc, clickCount: clickCount)
        }
        systemMonitor.onSessionActivityChanged = { [weak self] isInactive in
            guard let self else { return }
            self.toppingsService.setSessionInactive(isInactive)
            if isInactive {
                self.backgroundScanTask?.cancel()
                self.backgroundScanTask = nil
            } else {
                self.startLightweightRefreshLoop()
                Task { @MainActor [weak self] in
                    await self?.refreshCatalog(captureSnapshots: self?.isAnySnapshotUIOpen ?? false)
                }
            }
        }
        systemMonitor.onApplicationWillLaunch = { [weak self] app in
            self?.handleApplicationWillLaunch(app)
        }
        systemMonitor.onApplicationLaunched = { [weak self] app in
            self?.handleApplicationLaunched(app)
        }
        systemMonitor.onApplicationTerminated = { [weak self] pid, bundleID in
            self?.handleApplicationTerminated(pid: pid, bundleID: bundleID)
        }
        systemMonitor.onMenuBarWindowListChanged = { [weak self] in
            self?.handleMenuBarWindowListChanged()
        }
        systemMonitor.onWiFiLocationAuthorizationChanged = { [weak self] in
            self?.refreshWiFiLocationAuthorizationStatus()
        }
        let monitorReqs = automationMonitorRequirements
        if monitorReqs.needsWiFiSSID {
            refreshWiFiLocationAuthorizationStatus()
        }
        systemMonitor.start(
            hoverEnabled: settings.enableHoverTrigger,
            hoverDelayMs: settings.hoverTriggerDelayMs,
            scrollEnabled: settings.enableScrollTrigger,
            quickHideGesture: settings.menuBarQuickHideGesture,
            emptyMenuBarClickMode: settings.emptyMenuBarClickMode,
            needsBatteryCheck: monitorReqs.needsBattery,
            needsMicCheck: monitorReqs.needsMic,
            needsScreenSharingCheck: monitorReqs.needsScreenSharing,
            needsWiFiSSIDCheck: monitorReqs.needsWiFiSSID,
            needsTimeScheduleCheck: monitorReqs.needsTimeSchedule,
            hideMainStatusIcon: settings.hideMainStatusIcon
        )
        refreshManagedSystemModules(force: true)
        currentSystemContext = systemMonitor.currentContext
        lastEvaluatedContext = currentSystemContext

        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if displayMode == .collapsed && !separatorEngine.isPhysicallyCollapsed && !isReordering {
                separatorEngine.applyMode(.collapsed)
            }
            await refreshCatalog(captureSnapshots: true)
            // Safe one-time migration to macOS 27 Native Hiding + Automatic Overflow based on live geometry.
            if NativeAssessmentHidingService.isAvailable && !settings.hasMigratedToNativeMacOS27Default {
                if !settings.useNativeMacOS27Hiding {
                    if separatorEngine.currentBoundaries().mainToggleMinX == nil {
                        try? await Task.sleep(for: .milliseconds(350))
                        await refreshCatalog(captureSnapshots: false)
                    }
                    syncLiveRightOfToggleSectionsToActiveProfile()
                    settings.hidingEngine = .assessmentMode
                    settings.useNativeMacOS27Hiding = true
                    if settings.activeProfile.preferFloatingBar {
                        settings.startCollapsedOnLaunch = true
                        displayMode = .collapsed
                    }
                }
                settings.hasMigratedToNativeMacOS27Default = true
                saveSettings()
                separatorEngine.applyMode(displayMode)
                try? await Task.sleep(for: .milliseconds(250))
                await refreshCatalog(captureSnapshots: true)
            }
            // Always gate on Onboarding if not completed OR if required Accessibility permission is missing.
            if !settings.hasCompletedOnboarding || !isAccessibilityGranted {
                onRequestOpenOnboarding?()
            } else {
                if (catalogService.lastScanSawOverflowIndicator && !catalogService.lastOverflowIsExpanded)
                    || (items.count >= 8 && effectiveHidingEngine == .classicSpacer) {
                    await probeOverflowedMenuBarItemsIfNeeded(force: true)
                }
                // One-shot fast bootstrap (~180ms) if any hidden item lacks a cached real status bar glyph on disk.
                await bootstrapMissingHiddenGlyphsIfNeeded()
            }
        }

        startLightweightRefreshLoop()
        appDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.controlCenterVisibilityService.invalidateReadabilityProbeCache()
                self.systemMenuBarPrefs.invalidateReadabilityProbeCache()
                self.refreshPermissions(force: false)
            }
        }
        lastAppliedSettings = settings
        if let message = pendingLoadFailureMessage {
            pendingLoadFailureMessage = nil
            Task { @MainActor in
                let alert = NSAlert()
                alert.messageText = message
                NSApp.activate()
                alert.runModal()
            }
        }
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        autoCollapseTask?.cancel()
        removeInlineOutsideClickMonitor()
        cancelShowForUpdatesReveal(restoreHiding: false)
        backgroundScanTask?.cancel()
        windowChangeDebounceTask?.cancel()
        postTransitionSnapshotTask?.cancel()
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        clickCountsPersistTask?.cancel()
        clickCountsPersistTask = nil
        try? store.flushPendingSavesSync(settingsSnapshotForPersistence())
        if let appDidBecomeActiveObserver {
            NotificationCenter.default.removeObserver(appDidBecomeActiveObserver)
            self.appDidBecomeActiveObserver = nil
        }
        activeActivationTask?.cancel()
        activeActivationRestoreTask?.cancel()
        hiddenGlyphBootstrapTask?.cancel()
        focusMirrorSuspendTask?.cancel()
        delayedFocusOffVerificationTask?.cancel()
        for obs in dndStateObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        dndStateObservers.removeAll()
        for entry in launchProbeTasksByPID.values { entry.task.cancel() }
        launchProbeTasksByPID.removeAll()
        isHidingApplicationMenus = false
        for src in signalSources { src.cancel() }
        signalSources.removeAll()
        // Always restore hidden menu bar items on normal/signal termination so no icons remain stranded.
        DiagnosticRecorder.shared.record(
            .lifecycle,
            "AppState shutdown started",
            metadata: [
                "engine": effectiveHidingEngine.rawValue,
                "explicitQuit": "\(isExplicitQuitRequested)"
            ]
        )
        nativeHidingService.deactivateAll()
        controlCenterVisibilityService.restoreAllAndDeactivate(
            menuBarPrefs: systemMenuBarPrefs,
            triggerSyncNudgeForTeardown: true
        )
        DiagnosticRecorder.shared.flushSync()
        separatorEngine.isNativeHidingActive = false
        separatorEngine.applyMode(.allExpandedForOrganizing)
        appearanceOverlay.hideAll()
        toppingsService.stopAll()
        onRequestSyncToppingsIsland?()
        systemMonitor.stop()
        hotkeyManager.unregisterAll()
    }

    private func installCrashSafeSignalRestorers() {
        guard signalSources.isEmpty else { return }
        for sig in [SIGTERM, SIGINT] {
            Darwin.signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                Task { @MainActor in
                    self?.isExplicitQuitRequested = true
                    self?.shutdown()
                    NSApp.terminate(nil)
                }
            }
            src.resume()
            signalSources.append(src)
        }
    }

    func setSettingsMenuBarPreviewActive(_ active: Bool) {
        isSettingsMenuBarPreviewActive = active
    }

    func setSettingsWindowOpen(_ open: Bool) {
        isSettingsWindowOpen = open
        updateActivationPolicy()
        if open {
            refreshPermissions(force: true)
            if displayMode == .hiddenExpandedInline {
                autoCollapseTask?.cancel()
                removeInlineOutsideClickMonitor()
            }
            Task {
                await refreshCatalog(captureSnapshots: true)
                if self.catalogService.lastScanSawOverflowIndicator && !self.catalogService.lastOverflowIsExpanded {
                    await self.probeOverflowedMenuBarItemsIfNeeded(force: false)
                }
            }
        } else if displayMode == .hiddenExpandedInline {
            scheduleAutoCollapseIfNeeded()
        }
    }

    func setOnboardingWindowOpen(_ open: Bool) {
        isOnboardingWindowOpen = open
        updateActivationPolicy()
    }

    /// Retreats all management windows and hides the Dock icon while keeping Douhua Bar resident in the menu bar.
    func collapseWindowsToMenuBarAccessory() {
        isSettingsWindowOpen = false
        isOnboardingWindowOpen = false
        isHidingApplicationMenus = false
        isFloatingBarVisible = false
        isCommandBarVisible = false
        activePinnedSubBarGroupID = nil
        pendingFloatingBarGroupFilterID = nil
        pendingFloatingBarAnchorRect = nil
        pendingFloatingBarOpenedFromSubBar = false
        updateActivationPolicy()
    }

    /// Returns items that are genuinely hidden right now so Floating Bar never duplicates items already visible on the top bar.
    func currentlyHiddenBarItems(includeAlwaysHidden: Bool) -> [MenuBarItemSnapshot] {
        let mainMinX = separatorEngine.currentBoundaries().mainToggleMinX
        return items.filter { item in
            if item.section == .alwaysHidden && !includeAlwaysHidden {
                return false
            }
            if nativeHidingService.isBundleConcealed(item.bundleIdentifier)
                || controlCenterVisibilityService.isBundleConcealed(item.bundleIdentifier) {
                return true
            }
            if item.section == .alwaysShown {
                return false
            }

            // While top bar is collapsed, exclude any item that is physically sitting onscreen to the right of mainToggle.
            if displayMode == .collapsed && !item.isOffscreen {
                if let mainMinX, item.bounds.midX >= mainMinX - 2.0 {
                    return false
                }
                if ScreenMenuBarBounds.isOnscreen(item.bounds) {
                    return false
                }
            }
            return true
        }
    }

    private func updateActivationPolicy() {
        let shouldBeRegular = isSettingsWindowOpen || isOnboardingWindowOpen || isHidingApplicationMenus
        let targetPolicy: NSApplication.ActivationPolicy = shouldBeRegular ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }
        if isHidingApplicationMenus && !isSettingsWindowOpen && !isOnboardingWindowOpen {
            installMinimalEmptyMenuBarIfNeeded()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func setTemporaryAppMenusHidden(_ hidden: Bool) {
        guard isHidingApplicationMenus != hidden else { return }
        isHidingApplicationMenus = hidden
        updateActivationPolicy()
    }

    private func installMinimalEmptyMenuBarIfNeeded() {
        if let existing = NSApp.mainMenu, existing.items.count == 1 {
            return
        }
        let bar = NSMenu()
        let appItem = NSMenuItem()
        appItem.title = "Douhua"
        appItem.submenu = NSMenu(title: "Douhua")
        bar.addItem(appItem)
        NSApp.mainMenu = bar
    }

    private func migrateLegacyVolatileKeysIfNeeded() {
        var changed = false
        for idx in settings.profiles.indices {
            var updatedSections: [String: MenuBarSection] = [:]
            for rawKey in settings.profiles[idx].itemSections.keys.sorted() {
                guard let sec = settings.profiles[idx].itemSections[rawKey] else { continue }
                if let migrated = MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: rawKey) {
                    changed = true
                    if !migrated.isEmpty {
                        if let existing = updatedSections[migrated] {
                            if existing == .alwaysShown && sec != .alwaysShown {
                                updatedSections[migrated] = sec
                            }
                        } else {
                            updatedSections[migrated] = sec
                        }
                    }
                } else {
                    updatedSections[rawKey] = sec
                }
            }
            settings.profiles[idx].itemSections = updatedSections

            var dedupedOrder: [String] = []
            for rawID in settings.profiles[idx].itemOrder {
                let resolved = MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: rawID) ?? rawID
                if resolved != rawID { changed = true }
                if !resolved.isEmpty && !dedupedOrder.contains(resolved) {
                    dedupedOrder.append(resolved)
                }
            }
            if dedupedOrder != settings.profiles[idx].itemOrder {
                settings.profiles[idx].itemOrder = dedupedOrder
            }

            for gIdx in settings.profiles[idx].groups.indices {
                var dedupedIDs: [String] = []
                for rawID in settings.profiles[idx].groups[gIdx].canonicalIDs {
                    let resolved = MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: rawID) ?? rawID
                    if resolved != rawID { changed = true }
                    if !resolved.isEmpty && !dedupedIDs.contains(resolved) {
                        dedupedIDs.append(resolved)
                    }
                }
                settings.profiles[idx].groups[gIdx].canonicalIDs = dedupedIDs
            }
        }

        var cleanedClicks: [String: Int] = [:]
        for (rawKey, count) in settings.itemClickCounts {
            if let migrated = MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: rawKey) {
                changed = true
                if !migrated.isEmpty {
                    cleanedClicks[migrated, default: 0] += count
                }
            } else {
                cleanedClicks[rawKey, default: 0] += count
            }
        }
        settings.itemClickCounts = cleanedClicks

        var cleanedWatched = Set<String>()
        for rawKey in settings.showForUpdates.watchedCanonicalIDs {
            let resolved = MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: rawKey) ?? rawKey
            if resolved != rawKey { changed = true }
            if !resolved.isEmpty {
                cleanedWatched.insert(resolved)
            }
        }
        settings.showForUpdates.watchedCanonicalIDs = cleanedWatched

        var cleanedHotkeys: [String: ShortcutKeyCombo] = [:]
        for rawKey in settings.perItemHotkeys.keys.sorted() {
            guard let combo = settings.perItemHotkeys[rawKey] else { continue }
            if let migrated = MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: rawKey) {
                changed = true
                if !migrated.isEmpty && cleanedHotkeys[migrated] == nil {
                    cleanedHotkeys[migrated] = combo
                }
            } else {
                cleanedHotkeys[rawKey] = combo
            }
        }
        settings.perItemHotkeys = cleanedHotkeys

        if changed {
            try? store.save(settings)
        }
    }

    func setLanguage(_ language: AppLanguage) {
        settings.language = language
        saveSettings()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let ok = launchAtLogin.setEnabled(enabled)
        isLaunchAtLoginEnabled = launchAtLogin.isEnabled
        if enabled && !ok && launchAtLogin.requiresApproval {
            statusBannerMessage = "ℹ \(l10n.launchAtLoginApprovalBanner)"
        }
    }

    func refreshPermissions(force: Bool = false) {
        if force {
            controlCenterVisibilityService.invalidateReadabilityProbeCache()
            systemMenuBarPrefs.invalidateReadabilityProbeCache()
        }
        let prevAX = isAccessibilityGranted
        let prevSR = isScreenRecordingGranted
        let prevMBPlist = hasMenuBarPlistAccess
        let prevCCPlist = hasControlCenterPlistAccess
        isAccessibilityGranted = catalogService.hasAccessibilityPermission(prompt: false)
        isScreenRecordingGranted = catalogService.hasScreenRecordingPermission()
        hasMenuBarPlistAccess = systemMenuBarPrefs.hasMenuBarPlistBookmark
        hasControlCenterPlistAccess = controlCenterVisibilityService.hasControlCenterPlistAccess

        if prevAX != isAccessibilityGranted
            || prevSR != isScreenRecordingGranted
            || prevMBPlist != hasMenuBarPlistAccess
            || prevCCPlist != hasControlCenterPlistAccess {
            DiagnosticRecorder.shared.record(
                .permissions,
                "Permission state changed",
                metadata: [
                    "ax": "\(isAccessibilityGranted)",
                    "screenRecording": "\(isScreenRecordingGranted)",
                    "menuBarPlist": "\(hasMenuBarPlistAccess)",
                    "controlCenterPlist": "\(hasControlCenterPlistAccess)"
                ]
            )
        }

        let now = Date()
        if force || ((isSettingsWindowOpen || isOnboardingWindowOpen) && now.timeIntervalSince(lastHeavyPermissionsRefreshAt) >= 15.0) {
            lastHeavyPermissionsRefreshAt = now
            isLaunchAtLoginEnabled = launchAtLogin.isEnabled
            disabledSystemItems = systemMenuBarPrefs.readDisabledSystemItems()
            spacingPreset = systemMenuBarPrefs.currentSpacingPreset()
            trailingPreferredPositionsCount = systemMenuBarPrefs.readPreferredMenuBarPositions().count
        }
    }

    func requestControlCenterPlistAccess(
        attachedTo window: NSWindow? = nil,
        switchEngineOnGrant: Bool = false
    ) {
        controlCenterVisibilityService.requestControlCenterPlistAccess(attachedTo: window, l10n: l10n) { [weak self] granted in
            guard let self else { return }
            self.refreshPermissions(force: true)
            if granted {
                if switchEngineOnGrant {
                    self.setHidingEngine(.controlCenterNative, promptIfNeeded: false, attachedTo: window)
                } else {
                    self.syncNativeHidingIfNeeded()
                }
                self.statusBannerMessage = "✓ \(self.l10n.controlCenterPlistAccessTitle)"
            }
        }
    }

    func setSpacingPreset(_ preset: MenuBarSpacingPreset) {
        if systemMenuBarPrefs.applySpacingPreset(preset) {
            spacingPreset = preset
            statusBannerMessage = "✓ \(l10n.spacingTitle): \(l10n.spacingPresetTitle(preset))"
        } else {
            statusBannerMessage = l10n.saveFailed(l10n.spacingTitle)
        }
    }

    func requestMenuBarPlistAccess(attachedTo window: NSWindow? = nil) {
        systemMenuBarPrefs.requestMenuBarPlistAccess(attachedTo: window, l10n: l10n) { [weak self] granted in
            guard let self else { return }
            if granted {
                _ = self.systemMenuBarPrefs.syncDividerPreferredPositionsToPlist()
                self.statusBannerMessage = "✓ \(self.l10n.menuBarPlistAccessTitle)"
            }
            self.refreshPermissions(force: true)
        }
    }

    func requestAccessibilityWithHUD() {
        _ = catalogService.hasAccessibilityPermission(prompt: true)
        catalogService.openAccessibilitySettings()
        onRequestShowPermissionHUD?(.accessibility)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.refreshPermissions(force: true)
        }
    }

    func requestScreenRecordingWithHUD() {
        let granted = catalogService.requestScreenRecordingPermission()
        settings.enableScreenCaptureSnapshots = true
        saveSettings()
        if !granted {
            catalogService.openScreenRecordingSettings()
            onRequestShowPermissionHUD?(.screenRecording)
        }
        refreshPermissions(force: true)
    }

    private func invalidateCatalogScanDetectors() {
        windowChangeDetector.invalidate()
        fallbackIdleScanInvalidated = true
    }

    func refreshCatalog(captureSnapshots: Bool = false, isPeriodicIdleTick: Bool = false) async {
        if isRefreshingCatalog {
            pendingRefreshNeedsSnapshots = pendingRefreshNeedsSnapshots || captureSnapshots
            if !isPeriodicIdleTick {
                pendingRefreshIsExplicit = true
                await withCheckedContinuation { refreshWaiters.append($0) }
            }
            return
        }
        isRefreshingCatalog = true
        defer {
            isRefreshingCatalog = false
            let waiters = refreshWaiters
            refreshWaiters.removeAll()
            waiters.forEach { $0.resume() }
        }

        var nextCapture = captureSnapshots
        var nextIsPeriodicIdle = isPeriodicIdleTick
        while true {
            pendingRefreshNeedsSnapshots = false
            pendingRefreshIsExplicit = false
            await performRefreshCatalog(captureSnapshots: nextCapture, isPeriodicIdleTick: nextIsPeriodicIdle)
            guard pendingRefreshNeedsSnapshots || pendingRefreshIsExplicit else { break }
            nextCapture = pendingRefreshNeedsSnapshots
            nextIsPeriodicIdle = false
        }
    }

    private func performRefreshCatalog(captureSnapshots: Bool, isPeriodicIdleTick: Bool) async {
        refreshPermissions()
        // Skip redundant cross-process AX traversal ONLY on static periodic background ticks when
        // WindowServer's ordered menu bar window list has not changed (`WindowIDChangeDetector` pattern).
        // Explicit state-change refreshes never skip.
        let currentWindowSig = await catalogService.currentMenuBarWindowSignatureAsync()
        let isIdleCollapsedTick = isPeriodicIdleTick
            && !captureSnapshots
            && !isSettingsWindowOpen
            && !isFloatingBarVisible
            && displayMode == .collapsed
            && !items.isEmpty
            && controlCenterLastError == nil
            && nativeHidingLastError == nil
            && !hasActiveTemporaryActivationSession
            && !isBootstrappingHiddenGlyphs
            && activeLaunchGlyphCaptureBundles().isEmpty
        if isIdleCollapsedTick {
            // On macOS 27+, MenuBarAgent hosts third-party status items in remote scenes (windowID == 0),
            // so WindowServer's window list signature does not change when a new third-party icon appears.
            let hasSceneHostedItems = items.contains { !$0.isOffscreen && $0.windowID == 0 }
            if !currentWindowSig.isEmpty && !hasSceneHostedItems {
                if !windowChangeDetector.hasChanged(comparedTo: currentWindowSig) {
                    return
                }
            } else {
                let fallbackSig = computeFallbackIdleScanSignature()
                let effectiveIdleSkipWindow = platformStrategy.fallbackIdleScanSkipWindow * (systemMonitor.isOnBatteryOrLowPower ? 3.0 : 1.0)
                if !fallbackIdleScanInvalidated
                    && lastFallbackIdleScanSignature == fallbackSig
                    && Date().timeIntervalSince(lastFallbackIdleScanAt) < effectiveIdleSkipWindow {
                    return
                }
            }
        }
        windowChangeDetector.update(with: currentWindowSig)
        lastFallbackIdleScanSignature = computeFallbackIdleScanSignature()
        lastFallbackIdleScanAt = Date()
        fallbackIdleScanInvalidated = false
        if captureSnapshots && !isBootstrappingHiddenGlyphs {
            catalogService.invalidateCaptureGeneration()
        }

        // Re-assert physical collapsed state if MenuBarAgent reset/delayed divider layout on launch or wake.
        // CRITICAL: Never collapse while bootstrapping hidden status bar glyphs!
        if displayMode == .collapsed
            && !separatorEngine.isPhysicallyCollapsed
            && !isTemporarilyActivatingItem
            && !isReordering
            && !isBootstrappingHiddenGlyphs {
            separatorEngine.applyMode(.collapsed)
        }
        let boundaries = separatorEngine.currentBoundaries()
        let ownIDs = separatorEngine.ownStatusWindowNumbers()
        let scanned = await catalogService.scanMenuBarItems(
            boundaries: boundaries,
            ownWindowNumbers: ownIDs,
            profile: settings.activeProfile,
            ignoreDividerGeometryForSavedRules: separatorEngine.isNativeHidingActive,
            defaultSectionForUnsaved: settings.newItemsDefaultSection
        )

        let inFocusOffBannerCooldown = Date().timeIntervalSince(lastExplicitFocusDeactivatedAt) < 6.5
        if !nativeHidingService.isAssertionActive && !isBootstrappingHiddenGlyphs {
            if inFocusOffBannerCooldown {
                lastObservedSystemFocusActive = false
                lastObservedFocusTitle = ""
                lastObservedFocusGlyph = nil
                lastObservedFocusFallbackSymbol = "moon.fill"
            } else if let focusState = catalogService.readSystemFocusAXState() {
                lastObservedSystemFocusActive = true
                lastObservedFocusTitle = !focusState.title.isEmpty ? focusState.title : focusState.description
                lastObservedFocusFallbackSymbol = SystemFocusIconResolver.fallbackSymbolName(
                    title: focusState.title,
                    description: focusState.description
                )
                if captureSnapshots
                    && (effectiveHidingEngine == .assessmentMode || nativeHidingService.isAssertionActive || isAnySnapshotUIOpen)
                    && lastObservedFocusGlyph == nil
                    && settings.enableScreenCaptureSnapshots
                    && isScreenRecordingGranted {
                    lastObservedFocusGlyph = await catalogService.captureSystemFocusGlyph(frame: focusState.frame)
                }
            } else {
                lastObservedSystemFocusActive = scanned.contains {
                    catalogService.isSystemFocusItem($0) && !$0.isOffscreen && ScreenMenuBarBounds.isOnscreen($0.bounds)
                }
                if !lastObservedSystemFocusActive {
                    lastObservedFocusTitle = ""
                    lastObservedFocusGlyph = nil
                    lastObservedFocusFallbackSymbol = "moon.fill"
                }
            }
            syncFocusMirrorVisibility()
        }

        let suppressTransientFocusFlash = (effectiveHidingEngine == .assessmentMode)
            && (nativeHidingService.isAssertionActive || isBootstrappingHiddenGlyphs)
        if suppressTransientFocusFlash || inFocusOffBannerCooldown {
            lastKnownItemsByCanonicalKey = lastKnownItemsByCanonicalKey.filter { _, cached in
                !catalogService.isSystemFocusItem(cached)
            }
        }

        let activeConcealedNow = controlCenterVisibilityService.activeConcealedBundleIDs
        if activeConcealedNow != lastConcealedSetForDriftCycle {
            let newlyConcealed = activeConcealedNow.subtracting(lastConcealedSetForDriftCycle)
            if !newlyConcealed.isEmpty {
                grantConcealmentTransitionGrace(forBundles: newlyConcealed, duration: 1.5)
            }
            lastConcealedSetForDriftCycle = activeConcealedNow
            attemptedDriftHealBundlesForCurrentCycle.removeAll()
        }

        var mergedByKey: [String: MenuBarItemSnapshot] = [:]
        var needsConcealmentDriftHeal = false
        for var item in scanned {
            let cacheKey = item.key.canonicalID
            // Never cache legacy volatile strings or phantom MenuBarAgent entries.
            guard item.bundleIdentifier != "com.apple.MenuBarAgent" else { continue }
            if (suppressTransientFocusFlash || inFocusOffBannerCooldown) && catalogService.isSystemFocusItem(item) {
                continue
            }
            if displayMode == .collapsed
                && !hasActiveTemporaryActivationSession
                && !isReordering
                && !isBootstrappingHiddenGlyphs
                && !item.isOffscreen
                && item.bounds.width > 2
                && ScreenMenuBarBounds.isOnscreen(item.bounds)
                && controlCenterVisibilityService.isBundleConcealed(item.bundleIdentifier) {
                let bidLower = item.bundleIdentifier.lowercased()
                let now = Date()
                if isInConcealmentTransitionGrace(bundleID: item.bundleIdentifier, now: now) {
                    // Allow MenuBarAgent to finish asynchronously tearing down newly concealed scenes.
                } else if !attemptedDriftHealBundlesForCurrentCycle.contains(bidLower)
                    && now.timeIntervalSince(lastConcealmentDriftHealAtByBundle[bidLower] ?? .distantPast) >= 5.0 {
                    attemptedDriftHealBundlesForCurrentCycle.insert(bidLower)
                    if catalogService.isStatusItemActuallyHitTestableOnscreen(
                        item,
                        matchingPIDs: MenuBarReorderService.relatedProcessIDs(for: item)
                    ) {
                        lastConcealmentDriftHealAtByBundle[bidLower] = now
                        needsConcealmentDriftHeal = true
                    }
                }
            }
            // MenuBarAgent keeps stale AXPosition values on concealed scenes; mark concealed items offscreen
            // so background refreshes never try to crop empty bar pixels or neighboring icons at those rects.
            if nativeHidingService.isBundleConcealed(item.bundleIdentifier)
                || controlCenterVisibilityService.isBundleConcealed(item.bundleIdentifier) {
                item.isOffscreen = true
            }
            if let existing = mergedByKey[cacheKey] {
                if existing.isOffscreen && !item.isOffscreen {
                    mergedByKey[cacheKey] = item
                }
            } else {
                mergedByKey[cacheKey] = item
            }
            lastKnownItemsByCanonicalKey[cacheKey] = mergedByKey[cacheKey]
        }

        // Purge any residual legacy unstable keys from memory cache.
        lastKnownItemsByCanonicalKey = lastKnownItemsByCanonicalKey.filter { key, cached in
            cached.bundleIdentifier != "com.apple.MenuBarAgent"
                && MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: key) == nil
        }

        let excludedSystemBundles: Set<String> = [
            "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.MenuBarAgent"
        ]
        RunningAppCache.shared.pruneExitedProcesses()
        let runningApps = Array(RunningAppCache.shared.entriesByPID.values)
        var orderedInstancesByBundleLower: [String: [RunningAppCache.Entry]] = [:]
        for (bidLower, entries) in Dictionary(
            grouping: runningApps.compactMap { entry -> (String, RunningAppCache.Entry)? in
                guard let bid = entry.bundleIdentifier, !bid.isEmpty else { return nil }
                return (bid.lowercased(), entry)
            },
            by: \.0
        ) {
            let rawEntries = entries.map(\.1)
            let uiCandidates = rawEntries.filter { $0.activationPolicy != .prohibited }
            let effective = uiCandidates.isEmpty ? rawEntries : uiCandidates
            orderedInstancesByBundleLower[bidLower] = effective.sorted { lhs, rhs in
                let lDate = lhs.launchDate ?? .distantPast
                let rDate = rhs.launchDate ?? .distantPast
                if lDate != rDate { return lDate < rDate }
                return lhs.pid < rhs.pid
            }
        }

        recordObservedTopology(
            from: Array(mergedByKey.values),
            authoritativeForUnconcealedBundles: true
        )

        var unconcealedSingleInstanceLiveKeysByBundle: [String: [String]] = [:]
        for item in mergedByKey.values {
            let bidLower = item.bundleIdentifier.lowercased()
            guard !isBundleCurrentlyConcealed(item.bundleIdentifier),
                  (orderedInstancesByBundleLower[bidLower]?.count ?? 0) <= 1 else {
                continue
            }
            unconcealedSingleInstanceLiveKeysByBundle[item.bundleIdentifier, default: []].append(item.key.canonicalID)
        }
        let reconcile = MenuBarIdentityReconciler.reconcileSingleIconBundleDuplicates(
            liveKeysByBundle: unconcealedSingleInstanceLiveKeysByBundle,
            cachedKeys: Array(lastKnownItemsByCanonicalKey.keys),
            savedSections: settings.activeProfile.itemSections,
            excludedSystemBundles: excludedSystemBundles
        )
        for staleKey in reconcile.staleCachedKeysToDrop {
            lastKnownItemsByCanonicalKey.removeValue(forKey: staleKey)
        }
        if reconcile.updatedSavedSections != settings.activeProfile.itemSections,
           let pIdx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) {
            settings.profiles[pIdx].itemSections = reconcile.updatedSavedSections
            store.saveAsync(settingsSnapshotForPersistence())
        }
        for (liveKey, migratedSec) in reconcile.migratedSectionsForLiveKeys {
            mergedByKey[liveKey]?.section = migratedSec
            lastKnownItemsByCanonicalKey[liveKey]?.section = migratedSec
        }
        if !catalogService.lastScanSawOverflowIndicator {
            for (bid, _) in unconcealedSingleInstanceLiveKeysByBundle where !excludedSystemBundles.contains(bid) {
                let bidLower = bid.lowercased()
                for cacheKey in Array(lastKnownItemsByCanonicalKey.keys) where mergedByKey[cacheKey] == nil {
                    guard let cached = lastKnownItemsByCanonicalKey[cacheKey],
                          cached.bundleIdentifier.lowercased() == bidLower else {
                        continue
                    }
                    lastKnownItemsByCanonicalKey.removeValue(forKey: cacheKey)
                }
            }
        }
        let singleIconLiveBundles = Set(
            unconcealedSingleInstanceLiveKeysByBundle.compactMap { bid, keys -> String? in
                guard keys.count == 1,
                      !excludedSystemBundles.contains(bid),
                      let onlyKey = keys.first,
                      !MenuBarIdentityReconciler.isMultiSlotCanonicalID(onlyKey) else {
                    return nil
                }
                return bid
            }
        )

        // On macOS 27, hidden, auto-stacked overflowed, or natively-concealed items leave AXExtrasMenuBar.
        // Retain legitimate cached hidden items AND reconstruct multi-icon / multi-instance apps whose process is running
        // (including on cold launch while collapsed!) so sibling icons NEVER vanish!
        if displayMode != .allExpandedForOrganizing
            || catalogService.lastScanSawOverflowIndicator
            || nativeHidingService.isAssertionActive
            || controlCenterVisibilityService.isActive {
            let runningPIDs = Set(runningApps.map(\.pid))
            let runningByBundle = Dictionary(
                runningApps.compactMap { app -> (String, RunningAppCache.Entry)? in
                    guard let bid = app.bundleIdentifier, !bid.isEmpty else { return nil }
                    return (bid, app)
                },
                uniquingKeysWith: { first, _ in first }
            )
            let scannedBundles = Set(scanned.map(\.bundleIdentifier))

            for (cacheKey, cached) in lastKnownItemsByCanonicalKey where mergedByKey[cacheKey] == nil {
                if catalogService.isSystemFocusItem(cached) && !nativeHidingService.isAssertionActive {
                    lastKnownItemsByCanonicalKey.removeValue(forKey: cacheKey)
                    continue
                }
                let resolvedSection = settings.activeProfile.itemSections[cached.key.canonicalID]
                    ?? MenuBarIdentityReconciler.inheritedSavedSection(
                        forBundleID: cached.bundleIdentifier,
                        canonicalID: cached.key.canonicalID,
                        in: settings.activeProfile.itemSections
                    )
                    ?? (separatorEngine.isNativeHidingActive
                        ? (cached.isSystemItem ? .alwaysShown : settings.newItemsDefaultSection)
                        : cached.section)
                if let instOrdinal = MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: cacheKey) {
                    let instances = orderedInstancesByBundleLower[cached.bundleIdentifier.lowercased()] ?? []
                    guard instances.count >= instOrdinal else {
                        lastKnownItemsByCanonicalKey.removeValue(forKey: cacheKey)
                        continue
                    }
                    let instApp = instances[instOrdinal - 1]
                    if mergedByKey.values.contains(where: {
                        $0.pid == instApp.pid
                            && $0.bundleIdentifier.caseInsensitiveCompare(cached.bundleIdentifier) == .orderedSame
                            && MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: $0.key.canonicalID)
                                == MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: cacheKey)
                    }) {
                        continue
                    }
                    var preserved = cached
                    preserved.pid = instApp.pid
                    preserved.section = resolvedSection
                    preserved.isOffscreen = true
                    mergedByKey[cacheKey] = preserved
                    continue
                }
                let relatedCompanionApp: RunningAppCache.Entry? = (runningPIDs.contains(cached.pid) || runningByBundle[cached.bundleIdentifier] != nil)
                    ? nil
                    : runningApps.first(where: { app in
                        guard let appBid = app.bundleIdentifier, !appBid.isEmpty else { return false }
                        return BundleIdentityMatcher.areRelated(cached.bundleIdentifier, appBid)
                    })
                guard runningPIDs.contains(cached.pid)
                    || runningByBundle[cached.bundleIdentifier] != nil
                    || relatedCompanionApp != nil else {
                    lastKnownItemsByCanonicalKey.removeValue(forKey: cacheKey)
                    continue
                }
                if singleIconLiveBundles.contains(cached.bundleIdentifier)
                    && !MenuBarIdentityReconciler.isMultiSlotCanonicalID(cacheKey) {
                    lastKnownItemsByCanonicalKey.removeValue(forKey: cacheKey)
                    continue
                }
                if scannedBundles.contains(cached.bundleIdentifier)
                    && !isBundleCurrentlyConcealed(cached.bundleIdentifier)
                    && resolvedSection == .alwaysShown
                    && !catalogService.lastScanSawOverflowIndicator {
                    lastKnownItemsByCanonicalKey.removeValue(forKey: cacheKey)
                    continue
                }
                var preserved = cached
                if let instances = orderedInstancesByBundleLower[cached.bundleIdentifier.lowercased()], !instances.isEmpty {
                    preserved.pid = instances[0].pid
                } else if !runningPIDs.contains(cached.pid),
                          let liveApp = runningByBundle[cached.bundleIdentifier] ?? relatedCompanionApp {
                    preserved.pid = liveApp.pid
                }
                preserved.section = resolvedSection
                preserved.isOffscreen = true
                mergedByKey[cacheKey] = preserved
            }

            // Unified bundle-topology reconstruction covering BOTH single-process multi-icon apps
            // AND multi-instance apps (looping across 0..<instances.count so even when instance #2
            // reports an unread badge while instance #1 has zero AXSize, instance #1 is still rebuilt!).
            var targetHiddenBundlesLower: [String: MenuBarSection] = [:]
            for (savedKey, savedSection) in settings.activeProfile.itemSections where savedSection != .alwaysShown {
                guard MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: savedKey) == nil else { continue }
                let bid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: savedKey)
                let bidLower = bid.lowercased()
                guard !bidLower.isEmpty,
                      !excludedSystemBundles.contains(bid),
                      !bidLower.hasPrefix("com.apple.") else {
                    continue
                }
                if targetHiddenBundlesLower[bidLower] == nil || savedSection == .hidden {
                    targetHiddenBundlesLower[bidLower] = savedSection
                }
            }
            for item in mergedByKey.values where !item.isSystemItem && (item.section != .alwaysShown || isBundleCurrentlyConcealed(item.bundleIdentifier)) {
                let bidLower = item.bundleIdentifier.lowercased()
                guard !bidLower.isEmpty,
                      !excludedSystemBundles.contains(item.bundleIdentifier),
                      !bidLower.hasPrefix("com.apple."),
                      targetHiddenBundlesLower[bidLower] == nil else {
                    continue
                }
                targetHiddenBundlesLower[bidLower] = item.section
            }

            for (bidLower, defaultHiddenSection) in targetHiddenBundlesLower {
                let instances = orderedInstancesByBundleLower[bidLower] ?? []
                let companionApp: RunningAppCache.Entry? = instances.isEmpty
                    ? runningApps.first(where: { app in
                        guard let appBid = app.bundleIdentifier, !appBid.isEmpty else { return false }
                        return appBid.lowercased() == bidLower || BundleIdentityMatcher.areRelated(bidLower, appBid)
                    })
                    : nil
                guard !instances.isEmpty || companionApp != nil else { continue }

                var templates: [PersistedStatusItemTemplate] = persistedTopologyByBundleLower[bidLower] ?? []
                var templateKeys = Set(templates.map(\.key.canonicalID))

                for (savedKey, savedSec) in settings.activeProfile.itemSections {
                    guard MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: savedKey) == nil,
                          !MenuBarIdentityReconciler.isMultiInstanceCanonicalID(savedKey),
                          MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: savedKey).lowercased() == bidLower,
                          !templateKeys.contains(savedKey),
                          let entry = instances.first ?? companionApp else {
                        continue
                    }
                    let baseSnap = catalogService.reconstructRunningSavedItem(
                        canonicalID: savedKey,
                        savedSection: savedSec,
                        app: entry
                    )
                    templates.append(
                        PersistedStatusItemTemplate(
                            key: baseSnap.key,
                            displayName: baseSnap.displayName,
                            ownerName: baseSnap.ownerName,
                            bundleIdentifier: baseSnap.bundleIdentifier,
                            isMovable: baseSnap.isMovable
                        )
                    )
                    templateKeys.insert(baseSnap.key.canonicalID)
                }

                for item in mergedByKey.values where item.bundleIdentifier.lowercased() == bidLower {
                    let cid = item.key.canonicalID
                    guard !MenuBarIdentityReconciler.isMultiInstanceCanonicalID(cid),
                          MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: cid) == nil,
                          !templateKeys.contains(cid) else {
                        continue
                    }
                    templates.append(
                        PersistedStatusItemTemplate(
                            key: item.key,
                            displayName: item.displayName,
                            ownerName: item.ownerName,
                            bundleIdentifier: item.bundleIdentifier,
                            isMovable: item.isMovable
                        )
                    )
                    templateKeys.insert(cid)
                }

                if templates.isEmpty,
                   let entry = instances.first ?? companionApp {
                    let fallbackSnap = catalogService.reconstructRunningSavedItem(
                        canonicalID: entry.bundleIdentifier ?? bidLower,
                        savedSection: defaultHiddenSection,
                        app: entry
                    )
                    templates.append(
                        PersistedStatusItemTemplate(
                            key: fallbackSnap.key,
                            displayName: fallbackSnap.displayName,
                            ownerName: fallbackSnap.ownerName,
                            bundleIdentifier: fallbackSnap.bundleIdentifier,
                            isMovable: fallbackSnap.isMovable
                        )
                    )
                }

                if !instances.isEmpty {
                    for idx in 0..<instances.count {
                        let ordinal = idx + 1
                        let instEntry = instances[idx]
                        for tpl in templates {
                            var snap = catalogService.reconstructFromTemplate(
                                tpl,
                                savedSection: defaultHiddenSection,
                                app: instEntry,
                                instanceOrdinal: ordinal
                            )
                            let resolvedSec = settings.activeProfile.itemSections[snap.key.canonicalID]
                                ?? MenuBarIdentityReconciler.inheritedSavedSection(
                                    forBundleID: snap.bundleIdentifier,
                                    canonicalID: snap.key.canonicalID,
                                    in: settings.activeProfile.itemSections
                                )
                                ?? defaultHiddenSection
                            snap.section = resolvedSec

                            if var existing = mergedByKey[snap.key.canonicalID] {
                                if existing.pid != instEntry.pid {
                                    existing.pid = instEntry.pid
                                    mergedByKey[snap.key.canonicalID] = existing
                                    lastKnownItemsByCanonicalKey[snap.key.canonicalID] = existing
                                }
                            } else if templates.count == 1
                                && mergedByKey.values.contains(where: {
                                    $0.pid == instEntry.pid
                                        && $0.bundleIdentifier.caseInsensitiveCompare(tpl.bundleIdentifier) == .orderedSame
                                }) {
                                continue
                            } else {
                                mergedByKey[snap.key.canonicalID] = snap
                                lastKnownItemsByCanonicalKey[snap.key.canonicalID] = snap
                            }
                        }
                    }
                } else if let compEntry = companionApp {
                    for tpl in templates where mergedByKey[tpl.key.canonicalID] == nil {
                        var snap = catalogService.reconstructFromTemplate(
                            tpl,
                            savedSection: defaultHiddenSection,
                            app: compEntry,
                            instanceOrdinal: 1
                        )
                        let resolvedSec = settings.activeProfile.itemSections[snap.key.canonicalID]
                            ?? MenuBarIdentityReconciler.inheritedSavedSection(
                                forBundleID: snap.bundleIdentifier,
                                canonicalID: snap.key.canonicalID,
                                in: settings.activeProfile.itemSections
                            )
                            ?? defaultHiddenSection
                        snap.section = resolvedSec
                        mergedByKey[snap.key.canonicalID] = snap
                        lastKnownItemsByCanonicalKey[snap.key.canonicalID] = snap
                    }
                }
            }
        } else {
            let activeKeys = Set(scanned.map(\.key.canonicalID))
            lastKnownItemsByCanonicalKey = lastKnownItemsByCanonicalKey.filter { activeKeys.contains($0.key) }
        }

        let finalItems = mergedByKey.values.sorted { lhs, rhs in
            if lhs.isOffscreen != rhs.isOffscreen {
                return lhs.isOffscreen
            }
            if abs(lhs.bounds.x - rhs.bounds.x) > 0.5 {
                return lhs.bounds.x > rhs.bounds.x
            }
            return lhs.key.canonicalID < rhs.key.canonicalID
        }
        let itemsChanged = (self.items != finalItems)
        if itemsChanged {
            self.items = finalItems
        }
        if itemsChanged || self.lastScanDate == nil {
            self.lastScanDate = Date()
        }
        if self.isSystemOverflowDetected != catalogService.lastScanSawOverflowIndicator {
            self.isSystemOverflowDetected = catalogService.lastScanSawOverflowIndicator
        }
        let diagScanSig = "\(scanned.count)|\(finalItems.count)|\(catalogService.lastScanSawOverflowIndicator)|\(catalogService.lastOverflowIsExpanded)|\(finalItems.map { "\($0.key.canonicalID):\($0.section.rawValue):\($0.isOffscreen ? 1 : 0)" }.joined(separator: ","))"
        if diagScanSig != lastDiagScanSignature {
            lastDiagScanSignature = diagScanSig
            DiagnosticRecorder.shared.record(
                .scan,
                "Catalog scan updated",
                metadata: [
                    "scannedCount": "\(scanned.count)",
                    "totalItems": "\(finalItems.count)",
                    "sawOverflow": "\(catalogService.lastScanSawOverflowIndicator)",
                    "overflowExpanded": "\(catalogService.lastOverflowIsExpanded)",
                    "overflowMinX": catalogService.lastOverflowIndicatorMinX.map { String(format: "%.1f", $0) } ?? "nil",
                    "displayMode": "\(displayMode)",
                    "driftHeal": "\(needsConcealmentDriftHeal)"
                ]
            )
        }

        if !isReordering && !isTemporarilyActivatingItem && !isBootstrappingHiddenGlyphs {
            recomputeAutomaticOverflowIfNeeded()
            if needsConcealmentDriftHeal {
                controlCenterVisibilityService.invalidateCachedHiddenState()
            }
            syncNativeHidingIfNeeded()
            if needsConcealmentDriftHeal {
                systemMenuBarPrefs.requestTrailingPositionsNudgeForLiveVisibilityRefresh()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, let self else { return }
                    self.invalidateCatalogScanDetectors()
                    await self.refreshCatalog(captureSnapshots: false)
                }
            }
        }
        syncFocusMirrorVisibility()

        updateMenuBarStylingOverlay(boundaries: boundaries)
        evaluateOverflowProtectionIfNeeded(boundaries: boundaries)

        let displayKeyForLedger = currentDisplayWidthLedgerKey()
        let prevLedger = crowdingLaneLedger
        for item in finalItems where !item.isOffscreen && item.bounds.width >= 8.0 && item.bounds.width <= 420.0 {
            crowdingLaneLedger.recordWidth(item.bounds.width, canonicalID: item.key.canonicalID, displayKey: displayKeyForLedger)
        }
        if crowdingLaneLedger != prevLedger {
            scheduleSaveCrowdingLaneLedger()
        }
        evaluateBigScreenAutoExpandIfNeeded()

        catalogService.visualBadgeDiffThresholdPercent = (settings.showForUpdates.isEnabled && settings.showForUpdates.enableVisualBadgeDiff)
            ? settings.showForUpdates.visualDifferenceThresholdPercent
            : nil

        let canCaptureSnapshotsNow = captureSnapshots
            && !isProbingSystemFocus
            && !isReordering
            && !catalogService.lastOverflowIsExpanded
            && !catalogService.lastLiveActivityIsExpanded
            && !catalogService.isLiveActivityTransitioning
        let shouldCheckUpdates = settings.showForUpdates.isEnabled
        if captureSnapshots || shouldCheckUpdates {
            var changed = await catalogService.refreshSnapshotsIfAuthorized(
                for: finalItems,
                enabled: settings.enableScreenCaptureSnapshots && isScreenRecordingGranted && canCaptureSnapshotsNow,
                watchConfig: settings.showForUpdates,
                isAllExpandedForOrganizing: displayMode == .allExpandedForOrganizing && isReordering,
                allowUncachedDuringOverflow: true,
                allowPeriodicOnscreenRefresh: isLivePreviewVisiblyOpen,
                ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                rescanBoundsProvider: { [weak self] in
                    self?.catalogService.liveOnscreenBounds(for: finalItems) ?? [:]
                }
            )
            let visuallyChangedIDs = catalogService.consumeVisuallyUpdatedCanonicalIDs()
            if !isBootstrappingHiddenGlyphs
                && !visuallyChangedIDs.isEmpty
                && settings.showForUpdates.isEnabled
                && settings.showForUpdates.enableVisualBadgeDiff {
                let existingChangedIDs = Set(changed.map(\.key.canonicalID))
                for item in finalItems where visuallyChangedIDs.contains(item.key.canonicalID)
                    && !existingChangedIDs.contains(item.key.canonicalID)
                    && item.section != .alwaysShown
                    && settings.showForUpdates.watches(canonicalID: item.key.canonicalID) {
                    changed.append(item)
                }
            }
            if canCaptureSnapshotsNow {
                self.lastScanDate = Date()
            }
            if !changed.isEmpty && settings.showForUpdates.isEnabled && displayMode == .collapsed {
                if isBootstrappingHiddenGlyphs {
                    for item in changed where !pendingShowForUpdatesItems.contains(where: { $0.key.canonicalID == item.key.canonicalID }) {
                        pendingShowForUpdatesItems.append(item)
                    }
                } else {
                    handleShowForUpdates(changedItems: changed)
                }
            }
        }
    }

    private func currentEffectiveItemSpacingEstimate() -> Double {
        switch systemMenuBarPrefs.currentSpacingPreset() {
        case .tight: return 3.0
        case .compact: return 5.0
        case .systemDefault: return 7.0
        case .spacious: return 12.0
        }
    }

    private func currentDisplayWidthLedgerKey(for screen: NSScreen? = nil) -> String {
        let resolved = screen ?? NSScreen.main ?? NSScreen.screens.first
        let w = Int((resolved?.frame.width ?? 1440).rounded())
        let hasNotch = resolved?.auxiliaryTopRightArea != nil
        let spacing = systemMenuBarPrefs.currentSpacingPreset().rawValue
        return "\(w)-\(hasNotch ? "notch" : "flat")-\(spacing)"
    }

    func refreshWiFiLocationAuthorizationStatus() {
        let status = systemMonitor.wifiLocationAuthorizationStatus()
        isWiFiLocationAuthorized = (status == .authorizedAlways || status == .authorized)
        isWiFiLocationDenied = (status == .denied || status == .restricted)
    }

    func recoverAndResetMainStatusIcon() {
        if settings.hideMainStatusIcon {
            settings.hideMainStatusIcon = false
        }
        separatorEngine.resetMainToggleToVisiblePosition(preferredOffset: 220.0)
        if hasMenuBarPlistAccess {
            _ = systemMenuBarPrefs.syncDividerPreferredPositionsToPlist(
                mainOffset: 220.0,
                hiddenOffset: 248.0,
                alwaysOffset: 420.0,
                overwriteExistingMainPosition: true
            )
        }
        saveSettings()
        syncNativeHidingIfNeeded()
        statusBannerMessage = l10n.mainIconResetDoneBanner
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard let self else { return }
            self.invalidateCatalogScanDetectors()
            await self.refreshCatalog(captureSnapshots: self.isAnySnapshotUIOpen)
            if !self.separatorEngine.isMainToggleVisiblyOnscreen(allowCreationGrace: false)
                || self.catalogService.lastScanSawOverflowIndicator {
                self.recomputeAutomaticOverflowIfNeeded(expectedIncomingWidth: 44, forceImmediateCommit: true)
                self.syncNativeHidingIfNeeded()
            }
        }
    }

    func requestOrOpenWiFiLocationPermission() {
        systemMonitor.requestWiFiLocationPermission(openSettingsIfDenied: true)
        refreshWiFiLocationAuthorizationStatus()
    }

    func refreshManagedSystemModules(force: Bool = false) {
        if !force && Date().timeIntervalSince(lastSystemModulesRefreshAt) < 5.0 && !managedSystemModules.isEmpty {
            return
        }
        lastSystemModulesRefreshAt = Date()
        managedSystemModules = systemMenuBarPrefs.readAllKnownSystemModules()
    }

    func setSystemModuleVisible(moduleKey: String, isVisible: Bool) {
        _ = systemMenuBarPrefs.setSystemModuleVisibility(moduleKey: moduleKey, isVisible: isVisible)
        refreshManagedSystemModules(force: true)
        disabledSystemItems = systemMenuBarPrefs.readDisabledSystemItems()
    }

    func restoreJournaledSystemModules() {
        systemMenuBarPrefs.restoreJournaledSystemModules()
        refreshManagedSystemModules(force: true)
        disabledSystemItems = systemMenuBarPrefs.readDisabledSystemItems()
    }

    func icon(for item: MenuBarItemSnapshot) -> NSImage {
        catalogService.icon(
            for: item,
            useLiveSnapshots: settings.enableScreenCaptureSnapshots
        )
    }

    func liveSnapshotIfAvailable(for item: MenuBarItemSnapshot) -> NSImage? {
        guard settings.enableScreenCaptureSnapshots else { return nil }
        return catalogService.cachedLiveSnapshot(for: item)
    }

    func handleMainToggleClick(optionPressed: Bool) {
        if optionPressed {
            let next: SeparatorDisplayMode = (displayMode == .allExpandedForOrganizing)
                ? .collapsed
                : .allExpandedForOrganizing
            setDisplayMode(next)
            return
        }

        switch settings.primaryClickAction {
        case .floatingBar:
            toggleFloatingBar()
        case .inlineExpand:
            toggleInlineHiddenSection()
        case .commandBar:
            onRequestToggleCommandBar?()
        }
    }

    func toggleOrganizeMode() {
        onRequestHideFloatingBar?()
        isFloatingBarVisible = false
        let next: SeparatorDisplayMode = (displayMode == .allExpandedForOrganizing)
            ? .collapsed
            : .allExpandedForOrganizing
        setDisplayMode(next)
    }

    func toggleInlineHiddenSection() {
        onRequestHideFloatingBar?()
        isFloatingBarVisible = false
        let next: SeparatorDisplayMode = (displayMode == .collapsed) ? .hiddenExpandedInline : .collapsed
        setDisplayMode(next)
    }

    func toggleFloatingBar() {
        isFloatingBarOpenedByShowForUpdates = false
        if isFloatingBarVisible {
            onRequestHideFloatingBar?()
            isFloatingBarVisible = false
        } else {
            cleanupPendingActivationReveal(syncImmediately: true)
            activePinnedSubBarGroupID = nil
            pendingFloatingBarGroupFilterID = nil
            pendingFloatingBarAnchorRect = nil
            pendingFloatingBarOpenedFromSubBar = false
            // INSTANTANEOUS 0ms open using live items + persistent disk IconCache (never block on AX/SCK before showing!).
            if displayMode == .hiddenExpandedInline && settings.activeProfile.preferFloatingBar && !isSettingsWindowOpen {
                displayMode = .collapsed
                syncNativeHidingIfNeeded()
                separatorEngine.applyMode(.collapsed)
                setTemporaryAppMenusHidden(false)
            }
            onRequestShowFloatingBar?()
            isFloatingBarVisible = true
            scheduleAutoCollapseIfNeeded()

            // Refresh asynchronously in the background after the strip is already visible
            // (never drop MBAssessmentModeAssertion or expand all icons on open).
            hiddenGlyphBootstrapTask?.cancel()
            hiddenGlyphBootstrapTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.refreshCatalog(captureSnapshots: true)
                guard !Task.isCancelled else { return }
                await self.bootstrapMissingHiddenGlyphsIfNeeded(forceRecaptureAll: false, allowGlobalSuspensionPass: false)
                self.hasRefreshedHiddenGlyphsThisSession = true
            }
        }
    }

    /// Recaptures crisp real status bar glyphs for BOTH visible and hidden items (called by "Recapture Previews").
    func recaptureAllMenuBarGlyphs() async {
        catalogService.markGlyphsStale(for: items.map(\.key.canonicalID), olderThan: 0)
        await bootstrapMissingHiddenGlyphsIfNeeded(forceRecaptureAll: true)
        if catalogService.lastScanSawOverflowIndicator && !catalogService.lastOverflowIsExpanded {
            await probeOverflowedMenuBarItemsIfNeeded(force: true)
        }
        self.lastScanDate = Date()
    }

    private func currentlyVisibleThirdPartyBundlesForPeek(excludingBundleID: String? = nil) -> Set<String> {
        let myBid = Bundle.main.bundleIdentifier
        var result = Set<String>()
        for item in items {
            guard !item.isSystemItem,
                  !item.isOffscreen,
                  ScreenMenuBarBounds.isOnscreen(item.bounds),
                  !NativeHidingPlanner.protectedBundleIDs.contains(item.bundleIdentifier),
                  item.bundleIdentifier != myBid,
                  item.bundleIdentifier != excludingBundleID else {
                continue
            }
            result.insert(item.bundleIdentifier)
        }
        return result
    }

    /// Briefly peeks inside macOS 27's native `<<` overflow folder using a silent `MenuBarClientCore` assertion
    /// (temporarily concealing already-visible right-side icons so `MenuBarAgent` materializes all icons folded in `<<`),
    /// capturing newly launched/hidden items and crisp glyphs without moving dividers or the cursor.
    func probeOverflowedMenuBarItemsIfNeeded(force: Bool = false, targetBundleID: String? = nil) async {
        let shouldAttemptInClassicMode = (displayMode == .collapsed && !separatorEngine.isNativeHidingActive)
        guard isAccessibilityGranted,
              force || catalogService.lastScanSawOverflowIndicator || shouldAttemptInClassicMode,
              !catalogService.lastOverflowIsExpanded,
              !isReordering,
              !isTemporarilyActivatingItem,
              !isBootstrappingHiddenGlyphs,
              !isProbingSystemOverflow else {
            return
        }
        if !force {
            guard Date().timeIntervalSince(lastSystemOverflowProbeAt) >= 10.0,
                  !isPointerInActiveMenuBarOrFloatingBar() else {
                return
            }
        }

        isProbingSystemOverflow = true
        lastSystemOverflowProbeAt = Date()
        defer { isProbingSystemOverflow = false }

        if NativeAssessmentHidingService.isAvailable {
            let concealForPeek = currentlyVisibleThirdPartyBundlesForPeek(excludingBundleID: targetBundleID)
            if !concealForPeek.isEmpty {
                let suspensionLease = nativeHidingService.isAssertionActive
                    ? nativeHidingService.beginGlobalSuspension(reason: "overflowPeek")
                    : nil
                let runningBids = RunningAppCache.shared.bundleIDs
                if let releasePeek = await nativeHidingService.activateTemporaryPeek(
                    concealingBundleIDs: concealForPeek,
                    runningBundleIDs: runningBids,
                    ownBundleID: Bundle.main.bundleIdentifier
                ) {
                    defer {
                        releasePeek()
                        if let suspensionLease {
                            nativeHidingService.endGlobalSuspension(suspensionLease)
                        }
                        syncNativeHidingIfNeeded()
                    }

                    try? await Task.sleep(for: .milliseconds(260))
                    let peekScanned = await catalogService.scanMenuBarItems(
                        boundaries: separatorEngine.currentBoundaries(),
                        ownWindowNumbers: separatorEngine.ownStatusWindowNumbers(),
                        profile: settings.activeProfile,
                        ignoreDividerGeometryForSavedRules: true,
                        defaultSectionForUnsaved: settings.newItemsDefaultSection
                    )

                    let excludedSystemBundles: Set<String> = [
                        "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.MenuBarAgent"
                    ]
                    var newlyMaterialized: [MenuBarItemSnapshot] = []
                    for var cand in peekScanned {
                        guard cand.bundleIdentifier != "com.apple.MenuBarAgent",
                              !concealForPeek.contains(cand.bundleIdentifier) else {
                            continue
                        }
                        if let saved = settings.activeProfile.itemSections[cand.key.canonicalID] {
                            cand.section = saved
                        } else if !cand.isSystemItem {
                            cand.section = .alwaysShown
                        }
                        newlyMaterialized.append(cand)
                    }

                    if !newlyMaterialized.isEmpty {
                        recordObservedTopology(
                            from: newlyMaterialized,
                            authoritativeForUnconcealedBundles: false
                        )
                        _ = await catalogService.refreshSnapshotsIfAuthorized(
                            for: newlyMaterialized,
                            enabled: settings.enableScreenCaptureSnapshots && isScreenRecordingGranted,
                            watchConfig: settings.showForUpdates,
                            ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                            rescanBoundsProvider: { [weak self] in
                                self?.catalogService.liveOnscreenBounds(for: newlyMaterialized) ?? [:]
                            }
                        )
                    }

                    var mergedByKey = Dictionary(
                        self.items.map { ($0.key.canonicalID, $0) },
                        uniquingKeysWith: { first, _ in first }
                    )
                    for var item in newlyMaterialized {
                        if item.section != .alwaysShown {
                            item.isOffscreen = true
                        }
                        mergedByKey[item.key.canonicalID] = item
                        lastKnownItemsByCanonicalKey[item.key.canonicalID] = item
                    }

                    var liveKeysByBundle: [String: [String]] = [:]
                    for item in newlyMaterialized {
                        liveKeysByBundle[item.bundleIdentifier, default: []].append(item.key.canonicalID)
                    }
                    let reconcile = MenuBarIdentityReconciler.reconcileSingleIconBundleDuplicates(
                        liveKeysByBundle: liveKeysByBundle,
                        cachedKeys: Array(mergedByKey.keys),
                        savedSections: settings.activeProfile.itemSections,
                        excludedSystemBundles: excludedSystemBundles
                    )
                    for staleKey in reconcile.staleCachedKeysToDrop {
                        mergedByKey.removeValue(forKey: staleKey)
                        lastKnownItemsByCanonicalKey.removeValue(forKey: staleKey)
                    }

                    self.items = mergedByKey.values.sorted { lhs, rhs in
                        if lhs.isOffscreen != rhs.isOffscreen {
                            return lhs.isOffscreen
                        }
                        if abs(lhs.bounds.x - rhs.bounds.x) > 0.5 {
                            return lhs.bounds.x > rhs.bounds.x
                        }
                        return lhs.key.canonicalID < rhs.key.canonicalID
                    }
                    self.lastScanDate = Date()
                    return
                } else if let suspensionLease {
                    nativeHidingService.endGlobalSuspension(suspensionLease)
                    syncNativeHidingIfNeeded()
                }
            }
        }

        guard catalogService.toggleSystemOverflowChevron() else { return }
        try? await Task.sleep(for: .milliseconds(220))
        await refreshCatalog(captureSnapshots: true)

        if catalogService.lastOverflowIsExpanded {
            _ = catalogService.toggleSystemOverflowChevron()
            try? await Task.sleep(for: .milliseconds(120))
        }
    }

    func effectiveNotchFloorX(for rect: CodableRect? = nil) -> Double {
        ScreenMenuBarBounds.topBarZones(forQuartzRect: rect?.cgRect).rightOfNotchFloorX
    }

    /// Bartender 7 `settled-frame` equivalent: waits until every onscreen item's X origin and width
    /// stop sliding across consecutive AX polls before taking a ScreenCaptureKit snapshot.
    private func waitForSettledScan(
        targetBundleIDs: Set<String> = [],
        maxWaitMs: Int = 1100,
        requiredStableFrames: Int = 3,
        initialDelayMs: Int = 120
    ) async -> [MenuBarItemSnapshot] {
        RunningAppCache.shared.invalidate()
        catalogService.invalidateKnownEmptyPIDs()
        let stepMs = 60
        let maxSteps = max(1, maxWaitMs / stepMs)
        let notchFloor = effectiveNotchFloorX()
        if initialDelayMs > 0 {
            try? await Task.sleep(for: .milliseconds(initialDelayMs))
        }

        var previousFrames: [String: (x: Double, width: Double)] = [:]
        var stableCount = 0
        var latestScanned: [MenuBarItemSnapshot] = []
        let axTrusted = AXIsProcessTrusted()
        let targetedPIDs: Set<Int32>? = {
            guard !targetBundleIDs.isEmpty else { return nil }
            var pids = Set<Int32>()
            for entry in RunningAppCache.shared.entriesByPID.values {
                guard let bid = entry.bundleIdentifier, !bid.isEmpty else { continue }
                let lower = bid.lowercased()
                if lower == "com.apple.controlcenter"
                    || lower == "com.apple.menubaragent"
                    || targetBundleIDs.contains(where: {
                        $0.caseInsensitiveCompare(bid) == .orderedSame || BundleIdentityMatcher.areRelated($0, bid)
                    }) {
                    pids.insert(entry.pid)
                }
            }
            return pids.isEmpty ? nil : pids
        }()

        for step in 0..<maxSteps {
            if Task.isCancelled { break }
            let scanned = await catalogService.scanMenuBarItems(
                boundaries: separatorEngine.currentBoundaries(),
                ownWindowNumbers: separatorEngine.ownStatusWindowNumbers(),
                profile: settings.activeProfile,
                ignoreDividerGeometryForSavedRules: true,
                defaultSectionForUnsaved: settings.newItemsDefaultSection,
                onlyPIDs: targetedPIDs
            )
            latestScanned = scanned

            var currentFrames: [String: (x: Double, width: Double)] = [:]
            var materializedBundles = Set<String>()
            for item in scanned where !item.isOffscreen && ScreenMenuBarBounds.isOnscreen(item.bounds) {
                currentFrames[item.key.canonicalID] = (item.bounds.x, item.bounds.width)
                guard item.bounds.x >= notchFloor + 6.0 else { continue }
                let matchesTarget = targetBundleIDs.isEmpty || targetBundleIDs.contains { targetBid in
                    targetBid.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame
                        || BundleIdentityMatcher.isDirectCompanionHelper(targetBid, item.bundleIdentifier)
                }
                if !targetBundleIDs.isEmpty && matchesTarget && axTrusted && step >= 1 {
                    guard catalogService.isStatusItemActuallyHitTestableOnscreen(
                        item,
                        matchingPIDs: MenuBarReorderService.relatedProcessIDs(for: item)
                    ) else {
                        continue
                    }
                }
                materializedBundles.insert(item.bundleIdentifier)
            }

            let framesMatch = !previousFrames.isEmpty
                && previousFrames.count == currentFrames.count
                && currentFrames.allSatisfy { key, frame in
                    guard let prev = previousFrames[key] else { return false }
                    return abs(frame.x - prev.x) <= 0.5 && abs(frame.width - prev.width) <= 0.5
                }

            if framesMatch {
                stableCount += 1
            } else {
                stableCount = 0
            }
            previousFrames = currentFrames

            let targetsPresent = targetBundleIDs.isEmpty || targetBundleIDs.allSatisfy { targetBid in
                materializedBundles.contains {
                    $0.caseInsensitiveCompare(targetBid) == .orderedSame
                        || BundleIdentityMatcher.isDirectCompanionHelper($0, targetBid)
                }
            }
            if stableCount >= requiredStableFrames && (targetsPresent || step >= max(9, maxSteps - 2)) {
                break
            }

            try? await Task.sleep(for: .milliseconds(stepMs))
        }

        return latestScanned
    }

    /// Captures crisp real status bar glyphs via settled-frame double-buffered Native Mode slices
    /// so icons never collide with the notch, trigger 16-item `<<` overflow, or crop mid-animation.
    private func bootstrapMissingHiddenGlyphsIfNeeded(
        forceRecaptureAll: Bool = false,
        allowGlobalSuspensionPass: Bool = true
    ) async {
        refreshPermissions()
        guard settings.enableScreenCaptureSnapshots,
              catalogService.hasScreenRecordingPermission(),
              !isBootstrappingHiddenGlyphs,
              !isReordering,
              !isTemporarilyActivatingItem else {
            return
        }

        if forceRecaptureAll {
            attemptedCompatBootstrapBundlesThisSession.removeAll()
            bootstrapAttemptCountsByBundleLower.removeAll()
        }

        let hiddenItems = currentlyHiddenBarItems(includeAlwaysHidden: true)
        let itemNeedsBootstrapCapture: (MenuBarItemSnapshot) -> Bool = { item in
            self.liveSnapshotIfAvailable(for: item) == nil
                || self.catalogService.isGlyphStale(for: item.key.canonicalID)
        }
        if !forceRecaptureAll {
            let hasUncachedOrStaleGlyph = hiddenItems.contains(where: itemNeedsBootstrapCapture)
            guard hasUncachedOrStaleGlyph else { return }
        }

        isBootstrappingHiddenGlyphs = true
        defer {
            isBootstrappingHiddenGlyphs = false
            if !pendingShowForUpdatesItems.isEmpty {
                let queued = pendingShowForUpdatesItems
                pendingShowForUpdatesItems.removeAll()
                if displayMode == .collapsed && settings.showForUpdates.isEnabled {
                    Task { @MainActor [weak self] in
                        self?.handleShowForUpdates(changedItems: queued)
                    }
                }
            }
        }

        let engine = effectiveHidingEngine
        if engine == .controlCenterNative {
            await refreshCatalog(captureSnapshots: true)
            guard !Task.isCancelled else { return }

            let targetHiddenBundles: [String] = {
                var seen = Set<String>()
                var ordered: [String] = []
                for item in hiddenItems where !item.isSystemItem && !item.bundleIdentifier.isEmpty {
                    let lower = item.bundleIdentifier.lowercased()
                    let needsCapture: Bool
                    if forceRecaptureAll {
                        needsCapture = true
                    } else if allowGlobalSuspensionPass {
                        needsCapture = !attemptedCompatBootstrapBundlesThisSession.contains(item.bundleIdentifier)
                            && itemNeedsBootstrapCapture(item)
                    } else {
                        needsCapture = (bootstrapAttemptCountsByBundleLower[lower] ?? 0) < 2
                            && itemNeedsBootstrapCapture(item)
                    }
                    guard needsCapture, !seen.contains(item.bundleIdentifier) else { continue }
                    seen.insert(item.bundleIdentifier)
                    ordered.append(item.bundleIdentifier)
                }
                return ordered
            }()
            guard !targetHiddenBundles.isEmpty else { return }

            if allowGlobalSuspensionPass {
                let targetSet = Set(targetHiddenBundles)
                attemptedCompatBootstrapBundlesThisSession.formUnion(targetSet)
                let coverToken = await nativeHidingService.beginVisibilityCover(maxDurationSeconds: 3.6)
                let ccSuspensionLease = controlCenterVisibilityService.beginGlobalSuspension(
                    reason: "glyphBootstrapControlCenter",
                    triggerImmediateReconcile: false
                )
                let revealInitiatedAt = Date()
                syncNativeHidingIfNeeded()

                let scanned = await waitForSettledScan(
                    targetBundleIDs: targetSet,
                    maxWaitMs: 950,
                    requiredStableFrames: 3,
                    initialDelayMs: 200
                )
                let elapsedSinceReveal = Date().timeIntervalSince(revealInitiatedAt)
                if !Task.isCancelled && elapsedSinceReveal < 0.85 {
                    let remainingMs = Int(((0.85 - elapsedSinceReveal) * 1000.0).rounded(.up))
                    try? await Task.sleep(for: .milliseconds(max(1, remainingMs)))
                }
                var capturedAny = false
                if !Task.isCancelled {
                    let targetMaterialized = scanned.filter { item in
                        targetSet.contains(item.bundleIdentifier)
                            || targetSet.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper($0, item.bundleIdentifier) })
                    }
                    if !targetMaterialized.isEmpty {
                        recordObservedTopology(
                            from: targetMaterialized,
                            authoritativeForUnconcealedBundles: false
                        )
                        for item in targetMaterialized {
                            lastKnownItemsByCanonicalKey[item.key.canonicalID] = item
                        }
                    }
                    let captureCandidates = scanned.filter { item in
                        let matchesTarget = targetSet.contains(item.bundleIdentifier)
                            || targetSet.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper($0, item.bundleIdentifier) })
                        let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: item.bounds.cgRect)
                        guard matchesTarget,
                              !catalogService.lastOverflowIsExpanded,
                              !item.isOffscreen,
                              item.bounds.x >= zones.rightOfNotchFloorX + 4.0,
                              item.bounds.width > 1.5 else {
                            return false
                        }
                        if catalogService.lastScanSawOverflowIndicator,
                           let sameOverflowRight = ScreenMenuBarBounds.sameScreenOverflowRightEdge(
                               for: item.bounds.cgRect,
                               overflowFrames: catalogService.lastOverflowIndicatorFrames
                           ) {
                            return item.bounds.x >= sameOverflowRight + 4.0
                        }
                        return true
                    }
                    if !captureCandidates.isEmpty {
                        let preCount = captureCandidates.filter(itemNeedsBootstrapCapture).count
                        _ = await catalogService.refreshSnapshotsIfAuthorized(
                            for: captureCandidates,
                            enabled: true,
                            watchConfig: ShowForUpdatesConfig(isEnabled: false, revealSeconds: 0, watchedCanonicalIDs: []),
                            isAllExpandedForOrganizing: false,
                            allowUncachedDuringOverflow: true,
                            forceRecapture: forceRecaptureAll,
                            ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                            rescanBoundsProvider: { [weak self] in
                                self?.catalogService.liveOnscreenBounds(for: captureCandidates) ?? [:]
                            }
                        )
                        let postCount = captureCandidates.filter(itemNeedsBootstrapCapture).count
                        if forceRecaptureAll || postCount < preCount {
                            capturedAny = true
                        }
                    }
                }

                grantConcealmentTransitionGrace(forBundles: targetSet, duration: 1.6)
                controlCenterVisibilityService.endGlobalSuspension(ccSuspensionLease, triggerImmediateReconcile: false)
                syncNativeHidingIfNeeded()
                await SettledFrameCaptureService.waitForMenuBarToSettle()
                nativeHidingService.endVisibilityCover(coverToken)
                if capturedAny {
                    self.lastScanDate = Date()
                }
                try? await Task.sleep(for: .milliseconds(90))
                if !Task.isCancelled {
                    await refreshCatalog(captureSnapshots: false)
                }
                return
            }

            // Targeted per-bundle batch reveal when global suspension is disallowed (e.g. Floating Bar open).
            // Uses a single visibility cover across all chunks and yields leftmost `.alwaysShown` items
            // when headroom right of the notch is tight so newly revealed apps never clip behind `<<`.
            let batchSize = 3
            let totalChunks = (targetHiddenBundles.count + batchSize - 1) / batchSize
            let coverDuration = min(45.0, max(4.0, Double(totalChunks) * 3.0 + 1.5))
            let coverToken = await nativeHidingService.beginVisibilityCover(maxDurationSeconds: coverDuration)
            defer {
                if !activationTempConcealBundleIDs.isEmpty {
                    activationTempConcealBundleIDs.removeAll()
                }
                nativeHidingService.endVisibilityCover(coverToken)
            }

            let runningBids = RunningAppCache.shared.bundleIDs
            let activeScreen = NSScreen.main ?? NSScreen.screens.first
            let notchFloor = effectiveNotchFloorX()
            let visibleShownLeftmostX = items
                .filter {
                    !$0.isOffscreen
                        && ScreenMenuBarBounds.isOnscreen($0.bounds)
                        && (activeScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === activeScreen)
                        && !controlCenterVisibilityService.isBundleConcealed($0.bundleIdentifier)
                }
                .map(\.bounds.x)
                .min() ?? separatorEngine.currentBoundaries().mainToggleMinX ?? 9999.0
            let headroom = visibleShownLeftmostX - notchFloor
            let shouldYieldShownItems = headroom < 160.0 || catalogService.lastScanSawOverflowIndicator
            let yieldCandidates: Set<String> = {
                guard shouldYieldShownItems else { return [] }
                let ownBid = Bundle.main.bundleIdentifier
                let sortedShown = items
                    .filter {
                        !$0.isSystemItem
                            && $0.section == .alwaysShown
                            && !$0.isOffscreen
                            && ScreenMenuBarBounds.isOnscreen($0.bounds)
                            && (activeScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === activeScreen)
                            && !$0.bundleIdentifier.isEmpty
                            && $0.bundleIdentifier != ownBid
                            && !NativeHidingPlanner.protectedBundleIDs.contains($0.bundleIdentifier)
                            && !controlCenterVisibilityService.isBundleConcealed($0.bundleIdentifier)
                    }
                    .sorted { $0.bounds.x < $1.bounds.x }
                var picked = Set<String>()
                for item in sortedShown {
                    picked.insert(item.bundleIdentifier)
                    if picked.count >= 3 { break }
                }
                return picked
            }()

            var capturedAny = false
            for startIndex in stride(from: 0, to: targetHiddenBundles.count, by: batchSize) {
                guard !Task.isCancelled else { break }
                let chunk = Array(targetHiddenBundles[startIndex..<min(startIndex + batchSize, targetHiddenBundles.count)])
                let chunkSet = Set(chunk)

                var expandedRevealBundles = chunkSet
                for bid in chunk {
                    for runningBid in runningBids where BundleIdentityMatcher.isDirectCompanionHelper(bid, runningBid) {
                        expandedRevealBundles.insert(runningBid)
                    }
                }

                if !yieldCandidates.isEmpty {
                    activationTempConcealBundleIDs = yieldCandidates.subtracting(expandedRevealBundles)
                }
                var revealLeases: [UUID] = []
                for bid in expandedRevealBundles {
                    let lease = controlCenterVisibilityService.beginTemporaryReveal(
                        bundleID: bid,
                        triggerImmediateReconcile: false
                    )
                    revealLeases.append(lease)
                }
                let revealInitiatedAt = Date()
                syncNativeHidingIfNeeded()

                let scanned = await waitForSettledScan(
                    targetBundleIDs: expandedRevealBundles,
                    maxWaitMs: 950,
                    requiredStableFrames: 2,
                    initialDelayMs: 200
                )
                let elapsedSinceReveal = Date().timeIntervalSince(revealInitiatedAt)
                if !Task.isCancelled && elapsedSinceReveal < 0.85 {
                    let remainingMs = Int(((0.85 - elapsedSinceReveal) * 1000.0).rounded(.up))
                    try? await Task.sleep(for: .milliseconds(max(1, remainingMs)))
                }
                if !Task.isCancelled {
                    let targetMaterialized = scanned.filter { item in
                        expandedRevealBundles.contains(item.bundleIdentifier)
                            || expandedRevealBundles.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper($0, item.bundleIdentifier) })
                    }
                    if !targetMaterialized.isEmpty {
                        recordObservedTopology(
                            from: targetMaterialized,
                            authoritativeForUnconcealedBundles: false
                        )
                        for item in targetMaterialized {
                            lastKnownItemsByCanonicalKey[item.key.canonicalID] = item
                        }
                    }
                    let captureCandidates = scanned.filter { item in
                        let matchesTarget = expandedRevealBundles.contains(item.bundleIdentifier)
                            || expandedRevealBundles.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper($0, item.bundleIdentifier) })
                        let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: item.bounds.cgRect)
                        guard matchesTarget,
                              !catalogService.lastOverflowIsExpanded,
                              !item.isOffscreen,
                              item.bounds.x >= zones.rightOfNotchFloorX + 4.0,
                              item.bounds.width > 1.5 else {
                            return false
                        }
                        if catalogService.lastScanSawOverflowIndicator,
                           let sameOverflowRight = ScreenMenuBarBounds.sameScreenOverflowRightEdge(
                               for: item.bounds.cgRect,
                               overflowFrames: catalogService.lastOverflowIndicatorFrames
                           ) {
                            return item.bounds.x >= sameOverflowRight + 4.0
                        }
                        return true
                    }
                    if !captureCandidates.isEmpty {
                        let preCount = captureCandidates.filter(itemNeedsBootstrapCapture).count
                        _ = await catalogService.refreshSnapshotsIfAuthorized(
                            for: captureCandidates,
                            enabled: true,
                            watchConfig: ShowForUpdatesConfig(isEnabled: false, revealSeconds: 0, watchedCanonicalIDs: []),
                            isAllExpandedForOrganizing: false,
                            allowUncachedDuringOverflow: true,
                            forceRecapture: forceRecaptureAll,
                            ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                            rescanBoundsProvider: { [weak self] in
                                self?.catalogService.liveOnscreenBounds(for: captureCandidates) ?? [:]
                            }
                        )
                        let postCount = captureCandidates.filter(itemNeedsBootstrapCapture).count
                        if forceRecaptureAll || postCount < preCount {
                            capturedAny = true
                        }
                    }
                }

                for bid in chunk {
                    let lower = bid.lowercased()
                    if catalogService.hasFreshCachedGlyph(forBundleID: bid) {
                        bootstrapAttemptCountsByBundleLower.removeValue(forKey: lower)
                    } else {
                        bootstrapAttemptCountsByBundleLower[lower, default: 0] += 1
                    }
                }

                grantConcealmentTransitionGrace(forBundles: expandedRevealBundles.union(yieldCandidates), duration: 1.6)
                activationTempConcealBundleIDs.removeAll()
                for lease in revealLeases {
                    controlCenterVisibilityService.endTemporaryReveal(lease, triggerImmediateReconcile: false)
                }
                syncNativeHidingIfNeeded()
                await SettledFrameCaptureService.waitForMenuBarToSettle()
            }

            if capturedAny {
                self.lastScanDate = Date()
            }
            if !Task.isCancelled {
                await refreshCatalog(captureSnapshots: false)
            }
            return
        }

        if engine == .assessmentMode && NativeAssessmentHidingService.isAvailable {
            // Pass 1: Capture currently visible onscreen items cleanly while Native Hiding stays active.
            await refreshCatalog(captureSnapshots: true)
            guard !Task.isCancelled else { return }

            let targetHiddenBundles: [String] = {
                var seen = Set<String>()
                var ordered: [String] = []
                for item in hiddenItems where !item.isSystemItem && !item.bundleIdentifier.isEmpty {
                    let needsCapture = forceRecaptureAll || itemNeedsBootstrapCapture(item)
                    guard needsCapture, !seen.contains(item.bundleIdentifier) else { continue }
                    seen.insert(item.bundleIdentifier)
                    ordered.append(item.bundleIdentifier)
                }
                return ordered
            }()

            guard !targetHiddenBundles.isEmpty else { return }

            let ownBid = Bundle.main.bundleIdentifier
            let runningBids = RunningAppCache.shared.bundleIDs
            var allConcealableThirdParty = Set(
                items.filter { !$0.isSystemItem && !$0.bundleIdentifier.isEmpty }.map(\.bundleIdentifier)
            )
            for bid in runningBids where !bid.hasPrefix("com.apple.") {
                allConcealableThirdParty.insert(bid)
            }
            allConcealableThirdParty.subtract(NativeHidingPlanner.protectedBundleIDs)
            if let ownBid, !ownBid.isEmpty {
                allConcealableThirdParty.remove(ownBid)
            }

            var compatBundles: [String] = []
            var peekBundles: [String] = []
            for bid in targetHiddenBundles {
                if AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: bid)
                    || (runtimeAllowlistRevealFailureCounts[bid] ?? 0) >= 2 {
                    if forceRecaptureAll || !attemptedCompatBootstrapBundlesThisSession.contains(bid) {
                        compatBundles.append(bid)
                    }
                } else {
                    peekBundles.append(bid)
                }
            }

            defer {
                nativeHidingService.clearPeekOverride(triggerImmediateReconcile: false)
                syncNativeHidingIfNeeded()
            }

            // Pass 2A: Reveal up to 3 normal hidden apps per chunk using double-buffered peek assertions
            // (never dropping into a 16-item `<<` overflow burst) and wait for settled AX frames.
            for startIdx in stride(from: 0, to: peekBundles.count, by: 3) {
                if Task.isCancelled { return }
                let endIdx = min(startIdx + 3, peekBundles.count)
                let chunkSet = Set(peekBundles[startIdx..<endIdx])
                let concealForChunk = allConcealableThirdParty.subtracting(chunkSet)
                guard !concealForChunk.isEmpty else { continue }

                var allowedForChunk = runningBids
                    .union(items.map(\.bundleIdentifier).filter { !$0.isEmpty })
                    .union(NativeHidingPlanner.protectedBundleIDs)
                    .union(chunkSet)
                if let ownBid, !ownBid.isEmpty {
                    allowedForChunk.insert(ownBid)
                }
                allowedForChunk.subtract(concealForChunk)

                nativeHidingService.setPeekOverride(
                    allowedBundleIDs: allowedForChunk,
                    concealedBundleIDs: concealForChunk
                )
                await nativeHidingService.waitForPendingActivation(timeoutMs: 450)
                if Task.isCancelled { return }

                let scanned = await waitForSettledScan(
                    targetBundleIDs: chunkSet,
                    maxWaitMs: 950,
                    requiredStableFrames: 3
                )
                if Task.isCancelled { return }

                let chunkItems = scanned.filter {
                    let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: $0.bounds.cgRect)
                    return chunkSet.contains($0.bundleIdentifier)
                        && !$0.isOffscreen
                        && $0.bounds.x >= zones.rightOfNotchFloorX + 4.0
                        && $0.bounds.width > 1.5
                }
                let materializedSet = Set(chunkItems.map(\.bundleIdentifier))
                for missingBid in chunkSet.subtracting(materializedSet) {
                    if forceRecaptureAll || !attemptedCompatBootstrapBundlesThisSession.contains(missingBid) {
                        if !compatBundles.contains(missingBid) {
                            compatBundles.append(missingBid)
                        }
                    }
                }

                if !chunkItems.isEmpty {
                    recordObservedTopology(
                        from: chunkItems,
                        authoritativeForUnconcealedBundles: false
                    )
                    for item in chunkItems {
                        lastKnownItemsByCanonicalKey[item.key.canonicalID] = item
                    }
                    _ = await catalogService.refreshSnapshotsIfAuthorized(
                        for: chunkItems,
                        enabled: true,
                        watchConfig: settings.showForUpdates,
                        forceRecapture: forceRecaptureAll,
                        ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                        rescanBoundsProvider: { [weak self] in
                            self?.catalogService.liveOnscreenBounds(for: chunkItems) ?? [:]
                        }
                    )
                    let uncaptured = chunkItems.filter { liveSnapshotIfAvailable(for: $0) == nil }
                    if !uncaptured.isEmpty && !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(140))
                        let retryScanned = await waitForSettledScan(
                            targetBundleIDs: Set(uncaptured.map(\.bundleIdentifier)),
                            maxWaitMs: 650,
                            requiredStableFrames: 2
                        )
                        let retryKeys = Set(uncaptured.map(\.key.canonicalID))
                        let retryItems = retryScanned.filter {
                            let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: $0.bounds.cgRect)
                            return retryKeys.contains($0.key.canonicalID)
                                && !$0.isOffscreen
                                && $0.bounds.x >= zones.rightOfNotchFloorX + 4.0
                                && $0.bounds.width > 1.5
                        }
                        if !retryItems.isEmpty && !Task.isCancelled {
                            _ = await catalogService.refreshSnapshotsIfAuthorized(
                                for: retryItems,
                                enabled: true,
                                watchConfig: settings.showForUpdates,
                                forceRecapture: forceRecaptureAll,
                                ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                                rescanBoundsProvider: { [weak self] in
                                    self?.catalogService.liveOnscreenBounds(for: retryItems) ?? [:]
                                }
                            )
                        }
                    }
                }
            }

            nativeHidingService.clearPeekOverride(triggerImmediateReconcile: false)

            // Pass 2B: Single masked compatibility pass (max once per bundle per session or on explicit Recapture Previews)
            // using a Bartender-style MenuBarVisibilityCoverWindow so the user sees ZERO menu bar flashing.
            if allowGlobalSuspensionPass && !compatBundles.isEmpty && !Task.isCancelled {
                let compatSet = Set(compatBundles)
                attemptedCompatBootstrapBundlesThisSession.formUnion(compatSet)
                let coverToken = await nativeHidingService.beginVisibilityCover(maxDurationSeconds: 4.5)
                let suspensionLease = nativeHidingService.beginGlobalSuspension(reason: "glyphBootstrapCompat")

                let scanned = await waitForSettledScan(
                    targetBundleIDs: compatSet,
                    maxWaitMs: 950,
                    requiredStableFrames: 3
                )
                if !Task.isCancelled {
                    await captureAndRecordFocusStateFromAX()

                    var compatItems = scanned.filter { item in
                        let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: item.bounds.cgRect)
                        guard compatSet.contains(item.bundleIdentifier),
                              !catalogService.lastOverflowIsExpanded,
                              !item.isOffscreen,
                              item.bounds.x >= zones.rightOfNotchFloorX + 4.0,
                              item.bounds.width > 1.5 else {
                            return false
                        }
                        if catalogService.lastScanSawOverflowIndicator,
                           let sameOverflowRight = ScreenMenuBarBounds.sameScreenOverflowRightEdge(
                               for: item.bounds.cgRect,
                               overflowFrames: catalogService.lastOverflowIndicatorFrames
                           ) {
                            return item.bounds.x >= sameOverflowRight + 4.0
                        }
                        return true
                    }

                    var toggledOverflow = false
                    var usedExpandedOverflowTargetedCompat = false
                    if compatItems.isEmpty && catalogService.lastScanSawOverflowIndicator && !catalogService.lastOverflowIsExpanded {
                        toggledOverflow = catalogService.toggleSystemOverflowChevron()
                        if toggledOverflow {
                            let expandedScan = await waitForSettledScan(
                                targetBundleIDs: compatSet,
                                maxWaitMs: 900,
                                requiredStableFrames: 3
                            )
                            compatItems = expandedScan.filter { item in
                                let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: item.bounds.cgRect)
                                guard compatSet.contains(item.bundleIdentifier),
                                      liveSnapshotIfAvailable(for: item) == nil,
                                      !item.isOffscreen,
                                      item.bounds.x >= zones.screenMinX + 4.0,
                                      item.bounds.width >= 16.0 else {
                                    return false
                                }
                                // Exclude items intersecting the physical notch gap on the item's own screen.
                                return !zones.intersectsPhysicalNotch(item.bounds.cgRect)
                            }
                            usedExpandedOverflowTargetedCompat = !compatItems.isEmpty
                        }
                    }

                    if !compatItems.isEmpty && !Task.isCancelled {
                        recordObservedTopology(
                            from: compatItems,
                            authoritativeForUnconcealedBundles: false
                        )
                        for item in compatItems {
                            lastKnownItemsByCanonicalKey[item.key.canonicalID] = item
                        }
                        _ = await catalogService.refreshSnapshotsIfAuthorized(
                            for: compatItems,
                            enabled: true,
                            watchConfig: settings.showForUpdates,
                            isAllExpandedForOrganizing: false,
                            allowUncachedDuringOverflow: true,
                            allowTargetedCompatDuringExpandedOverflow: usedExpandedOverflowTargetedCompat,
                            ownStatusItemFrames: separatorEngine.liveVisibleStatusItemFramesInCG(),
                            rescanBoundsProvider: { [weak self] in
                                self?.catalogService.liveOnscreenBounds(for: compatItems) ?? [:]
                            }
                        )
                    }
                    if toggledOverflow && catalogService.lastOverflowIsExpanded {
                        _ = catalogService.toggleSystemOverflowChevron()
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }

                nativeHidingService.endGlobalSuspension(suspensionLease, triggerImmediateReconcile: false)
                syncNativeHidingIfNeeded()
                try? await Task.sleep(for: .milliseconds(110))
                nativeHidingService.endVisibilityCover(coverToken)
            } else {
                syncNativeHidingIfNeeded()
            }

            try? await Task.sleep(for: .milliseconds(160))
            self.lastScanDate = Date()
            if !Task.isCancelled {
                await refreshCatalog(captureSnapshots: false)
            }
            return
        }

        // Legacy Classic Mode fallback
        if displayMode == .collapsed {
            let needsAlwaysHidden = hiddenItems.contains { $0.section == .alwaysHidden && (forceRecaptureAll || liveSnapshotIfAvailable(for: $0) == nil) }
            separatorEngine.applyMode(needsAlwaysHidden ? .allExpandedForOrganizing : .hiddenExpandedInline)
            try? await Task.sleep(for: .milliseconds(280))
            await refreshCatalog(captureSnapshots: true)
            if displayMode == .collapsed && !isReordering {
                separatorEngine.applyMode(.collapsed)
                try? await Task.sleep(for: .milliseconds(120))
                await refreshCatalog(captureSnapshots: false)
            }
        } else {
            await refreshCatalog(captureSnapshots: true)
        }
    }

    func toggleFocusMode() {
        cancelShowForUpdatesReveal(restoreHiding: false)
        invalidateCatalogScanDetectors()
        attemptedDriftHealBundlesForCurrentCycle.removeAll()
        controlCenterVisibilityService.invalidateCachedHiddenState()
        catalogService.recordHidingLayoutTransition(cooldownSeconds: 0.92)
        if isFocusModeActive {
            isFocusModeActive = false
            let restore = preFocusMode ?? (settings.startCollapsedOnLaunch ? .collapsed : .hiddenExpandedInline)
            preFocusMode = nil
            displayMode = restore
            syncNativeHidingIfNeeded()
            separatorEngine.applySettings(settings, mode: restore, focusMode: false)
        } else {
            preFocusMode = displayMode
            isFocusModeActive = true
            setTemporaryAppMenusHidden(false)
            onRequestHideFloatingBar?()
            isFloatingBarVisible = false
            displayMode = .collapsed
            syncNativeHidingIfNeeded()
            separatorEngine.applySettings(settings, mode: .collapsed, focusMode: true)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            await refreshCatalog(captureSnapshots: false)
        }
    }

    func playToppingNotificationSound() {
        toppingsService.playNotificationSound(
            mode: settings.toppingSoundMode,
            systemName: settings.toppingSystemSoundName,
            customPath: settings.toppingCustomSoundPath,
            volume: settings.toppingSoundVolume
        )
    }

    func updateActiveProfileAutoCollapse(enabled: Bool? = nil, delay: Double? = nil) {
        guard let idx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else { return }
        if let enabled {
            settings.profiles[idx].autoCollapseEnabled = enabled
        }
        if let delay {
            settings.profiles[idx].autoCollapseDelay = min(
                max(delay, BarProfile.autoCollapseDelayRange.lowerBound),
                BarProfile.autoCollapseDelayRange.upperBound
            )
        }
        saveSettings()
        scheduleAutoCollapseIfNeeded()
    }

    func setDisplayMode(_ mode: SeparatorDisplayMode, allowFloatingBarFallback: Bool = true) {
        if mode == .hiddenExpandedInline {
            WindowServerBridge.requestAutoHiddenMenuBarVisibilityIfNeeded()
            if allowFloatingBarFallback,
               settings.autoFallbackToFloatingBarOnOverflow,
               shouldFallbackInlineExpandToFloatingBar() {
                activePinnedSubBarGroupID = nil
                pendingFloatingBarGroupFilterID = nil
                pendingFloatingBarAnchorRect = nil
                pendingFloatingBarOpenedFromSubBar = false
                if !isFloatingBarVisible {
                    onRequestShowFloatingBar?()
                    isFloatingBarVisible = true
                }
                scheduleAutoCollapseIfNeeded()
                return
            }
        }
        cancelShowForUpdatesReveal(restoreHiding: false)
        DiagnosticRecorder.shared.record(
            .hiding,
            "Display mode changing",
            metadata: [
                "from": "\(displayMode)",
                "to": "\(mode)",
                "engine": effectiveHidingEngine.rawValue
            ]
        )
        invalidateCatalogScanDetectors()
        attemptedDriftHealBundlesForCurrentCycle.removeAll()
        crowdingDebouncer.resetPending()
        isFocusModeActive = false
        preFocusMode = nil
        displayMode = mode
        if mode == .collapsed {
            activationGeneration &+= 1
            isTemporarilyActivatingItem = false
            cleanupPendingActivationReveal(syncImmediately: false)
            controlCenterVisibilityService.invalidateCachedHiddenState()
            setTemporaryAppMenusHidden(false)
            removeInlineOutsideClickMonitor()
        } else {
            lastExplicitExpandAt = Date()
        }
        syncNativeHidingIfNeeded()
        catalogService.recordHidingLayoutTransition(cooldownSeconds: 0.92)
        separatorEngine.applySettings(settings, mode: mode, focusMode: false)
        scheduleAutoCollapseIfNeeded()
        Task {
            let settleMs = (mode == .collapsed) ? 180 : 950
            try? await Task.sleep(for: .milliseconds(settleMs))
            await refreshCatalog(captureSnapshots: mode == .hiddenExpandedInline || mode == .allExpandedForOrganizing)
        }
    }

    func requestExplicitQuit() {
        isExplicitQuitRequested = true
        NSApp.terminate(nil)
    }

    func resetMenuBarVisibility() {
        cancelShowForUpdatesReveal(restoreHiding: false)
        cleanupPendingActivationReveal(syncImmediately: false)
        automaticOverflowBundleIDs.removeAll()
        crowdingDebouncer.resetPending()
        isFocusModeActive = false
        isOverflowCollapsed = false
        isFloatingBarOpenedByShowForUpdates = false
        preFocusMode = nil
        preOverflowMode = nil
        let forceAllowAll = knownThirdPartyMenuBarBundleIDs(includeHistoricalClickCounts: true)
            .union(concealedOrManagedHiddenBundleIDs())
        nativeHidingService.deactivateAll()
        controlCenterVisibilityService.restoreAllAndDeactivate(
            menuBarPrefs: systemMenuBarPrefs,
            additionalForceAllowBundles: forceAllowAll
        )
        separatorEngine.isNativeHidingActive = false
        setTemporaryAppMenusHidden(false)
        onRequestHideFloatingBar?()
        isFloatingBarVisible = false
        displayMode = .allExpandedForOrganizing
        separatorEngine.forceRestoreAllIconsAndAnchors()
        separatorEngine.applySettings(settings, mode: .allExpandedForOrganizing, focusMode: false)
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            await refreshCatalog(captureSnapshots: true)
        }
        statusBannerMessage = l10n.resetVisibilityBtn
    }

    func restartControlCenter() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["ControlCenter"]
        try? task.run()
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            await refreshCatalog(captureSnapshots: true)
        }
    }

    private func cleanupPendingActivationReveal(syncImmediately: Bool) {
        activeActivationTask?.cancel()
        activeActivationTask = nil
        activeActivationRestoreTask?.cancel()
        activeActivationRestoreTask = nil

        if let release = activeActivationClassicRelease {
            activeActivationClassicRelease = nil
            release()
        }

        if activeActivationUsedSoloPeek {
            activeActivationUsedSoloPeek = false
            nativeHidingService.clearPeekOverride(triggerImmediateReconcile: false)
        }

        if activeActivationToggledOverflow {
            activeActivationToggledOverflow = false
            if catalogService.lastOverflowIsExpanded {
                _ = catalogService.toggleSystemOverflowChevron()
            }
        }

        if activeActivationHidAppMenus {
            activeActivationHidAppMenus = false
            setTemporaryAppMenusHidden(false)
        }

        activationTempConcealBundleIDs.removeAll()

        if let suspLease = activeActivationSuspensionLease {
            activeActivationSuspensionLease = nil
            nativeHidingService.endGlobalSuspension(suspLease, triggerImmediateReconcile: false)
        }

        for extra in activeActivationExtraRevealLeases {
            nativeHidingService.endTemporaryReveal(extra, triggerImmediateReconcile: false)
        }
        activeActivationExtraRevealLeases.removeAll()

        if let lease = activeActivationRevealLease {
            activeActivationRevealLease = nil
            nativeHidingService.endTemporaryReveal(lease, triggerImmediateReconcile: false)
        }

        if let ccLease = activeActivationCCRevealLease {
            activeActivationCCRevealLease = nil
            controlCenterVisibilityService.endTemporaryReveal(ccLease, triggerImmediateReconcile: false)
        }

        if syncImmediately {
            syncNativeHidingIfNeeded()
        }
    }

    private func pollOnscreenMatch(
        for target: MenuBarItemSnapshot,
        notchFloorX: Double,
        maxAttempts: Int,
        requiredStableChecks: Int = 2,
        allowLeftOfNotch: Bool = false
    ) async -> MenuBarItemSnapshot? {
        let targetPIDs = MenuBarReorderService.relatedProcessIDs(for: target)
        var lastMidX: Double?
        var stableCount = 0
        for attempt in 0..<max(1, maxAttempts) {
            try? await Task.sleep(for: .milliseconds(45))
            if targetPIDs.isEmpty {
                catalogService.invalidateKnownEmptyPIDs()
            } else {
                catalogService.invalidateKnownEmptyPIDs(for: targetPIDs)
            }
            let scanned = await catalogService.scanMenuBarItems(
                boundaries: separatorEngine.currentBoundaries(),
                ownWindowNumbers: separatorEngine.ownStatusWindowNumbers(),
                profile: settings.activeProfile,
                ignoreDividerGeometryForSavedRules: true,
                defaultSectionForUnsaved: settings.newItemsDefaultSection,
                onlyPIDs: targetPIDs.isEmpty ? nil : targetPIDs
            )
            let isTargetPIDAlive = RunningAppCache.isProcessAlive(target.pid)
            let hasMultipleInstances = RunningAppCache.shared.orderedInstanceEntries(forBundleID: target.bundleIdentifier).count > 1
            let matchedItem: MenuBarItemSnapshot?
            if isTargetPIDAlive && hasMultipleInstances {
                matchedItem = scanned.first(where: { $0.key.canonicalID == target.key.canonicalID && $0.pid == target.pid })
                    ?? scanned.first(where: {
                        $0.bundleIdentifier.caseInsensitiveCompare(target.bundleIdentifier) == .orderedSame
                            && $0.pid == target.pid
                    })
            } else {
                matchedItem = scanned.first(where: { $0.key.canonicalID == target.key.canonicalID && $0.pid == target.pid })
                    ?? scanned.first(where: { $0.key.canonicalID == target.key.canonicalID })
                    ?? scanned.first(where: { $0.bundleIdentifier == target.bundleIdentifier && $0.pid == target.pid })
                    ?? scanned.first(where: { $0.bundleIdentifier == target.bundleIdentifier })
            }
            if let match = matchedItem,
               !match.isOffscreen,
               match.bounds.width > 2 {
                let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: match.bounds.cgRect)
                let inValidZone: Bool = allowLeftOfNotch
                    ? (match.bounds.x >= zones.screenMinX + 4.0 && !zones.intersectsPhysicalNotch(match.bounds.cgRect))
                    : (match.bounds.x >= zones.rightOfNotchFloorX)
                guard inValidZone else {
                    lastMidX = nil
                    stableCount = 0
                    continue
                }
                if let prev = lastMidX, abs(prev - match.bounds.midX) <= 1.5 {
                    stableCount += 1
                } else {
                    stableCount = 0
                }
                lastMidX = match.bounds.midX
                if stableCount >= max(0, requiredStableChecks - 1) {
                    if catalogService.isStatusItemActuallyHitTestableOnscreen(match, matchingPIDs: targetPIDs) || attempt >= 3 {
                        return match
                    }
                }
            } else {
                lastMidX = nil
                stableCount = 0
            }
        }
        return nil
    }

    func activateItemWaitingForClick(
        _ item: MenuBarItemSnapshot,
        clickKind: MenuBarClickKind = .left,
        modifierFlags: NSEvent.ModifierFlags = []
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            activateItem(item, clickKind: clickKind, modifierFlags: modifierFlags) { ok in
                continuation.resume(returning: ok)
            }
        }
    }

    func activateItem(
        _ item: MenuBarItemSnapshot,
        clickKind: MenuBarClickKind = .left,
        modifierFlags: NSEvent.ModifierFlags = [],
        onClickDelivered: (@MainActor (Bool) -> Void)? = nil
    ) {
        (onRequestHideFloatingBarImmediately ?? onRequestHideFloatingBar)?()
        isFloatingBarVisible = false
        systemMonitor.recordManualDismiss()

        hiddenGlyphBootstrapTask?.cancel()
        hiddenGlyphBootstrapTask = nil
        nativeHidingService.clearPeekOverride(triggerImmediateReconcile: false)

        let wasConcealedBeforeCleanup = nativeHidingService.isBundleConcealed(item.bundleIdentifier)
            || controlCenterVisibilityService.isBundleConcealed(item.bundleIdentifier)
        activationGeneration &+= 1
        let gen = activationGeneration
        cleanupPendingActivationReveal(syncImmediately: false)

        recordItemClickCountIncrement(for: item.key.canonicalID)

        let priorMode = displayMode
        let engine = effectiveHidingEngine
        let itemScreenRect = (!item.isOffscreen && ScreenMenuBarBounds.isOnscreen(item.bounds)) ? item.bounds : nil
        let targetScreen = itemScreenRect.flatMap { ScreenMenuBarBounds.quartzScreen(for: $0.cgRect) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let notchFloorNow = effectiveNotchFloorX(for: itemScreenRect)
        let liveWindowRect = item.windowID > 0 ? MenuBarReorderService.liveWindowBounds(for: item.windowID) : nil
        let isLiveOffscreenOrFolded = item.isOffscreen
            || !ScreenMenuBarBounds.isOnscreen(item.bounds)
            || item.bounds.x < notchFloorNow
            || (item.windowID > 0 && (liveWindowRect == nil || !ScreenMenuBarBounds.isOnscreen(CodableRect(liveWindowRect!)) || Double(liveWindowRect!.minX) < notchFloorNow))
        let ccConcealed = controlCenterVisibilityService.isBundleConcealed(item.bundleIdentifier)
        let assessmentActive = nativeHidingService.isAssertionActive
        let needsControlCenterReveal = ccConcealed
            || (engine == .controlCenterNative && (wasConcealedBeforeCleanup || isLiveOffscreenOrFolded || item.section != .alwaysShown))
        let needsAssessmentReveal = assessmentActive
            || (engine == .assessmentMode && (wasConcealedBeforeCleanup || isLiveOffscreenOrFolded || item.section != .alwaysShown))
        let needsClassicOverflowPeek = !needsControlCenterReveal
            && !needsAssessmentReveal
            && (engine == .classicSpacer)
            && isLiveOffscreenOrFolded
            && NativeAssessmentHidingService.isAvailable

        var relatedTargetBundles: Set<String> = []
        if !item.bundleIdentifier.isEmpty {
            relatedTargetBundles.insert(item.bundleIdentifier)
            for bid in RunningAppCache.shared.bundleIDs where BundleIdentityMatcher.areRelated(bid, item.bundleIdentifier) {
                relatedTargetBundles.insert(bid)
            }
        }

        let relatedPIDs = MenuBarReorderService.relatedProcessIDs(for: item)
        if relatedPIDs.isEmpty {
            catalogService.invalidateKnownEmptyPIDs()
        } else {
            catalogService.invalidateKnownEmptyPIDs(for: relatedPIDs)
        }
        DiagnosticRecorder.shared.record(
            .activation,
            "activateItem started",
            metadata: [
                "canonicalID": item.key.canonicalID,
                "bundleID": item.bundleIdentifier,
                "pid": "\(item.pid)",
                "windowID": "\(item.windowID)",
                "clickKind": "\(clickKind)",
                "engine": engine.rawValue,
                "bounds": "\(Int(item.bounds.x)),\(Int(item.bounds.y)) \(Int(item.bounds.width))x\(Int(item.bounds.height))",
                "isOffscreen": "\(item.isOffscreen)",
                "isLiveOffscreenOrFolded": "\(isLiveOffscreenOrFolded)",
                "ccConcealed": "\(ccConcealed)",
                "assessmentActive": "\(assessmentActive)",
                "priorMode": "\(priorMode)"
            ]
        )

        activeActivationTask = Task { @MainActor [weak self] in
            var deliveredClickResult: Bool?
            defer {
                onClickDelivered?(deliveredClickResult ?? false)
            }
            guard let self else { return }
            self.isTemporarilyActivatingItem = true
            defer {
                if self.activationGeneration == gen {
                    self.isTemporarilyActivatingItem = false
                }
            }
            let notchFloorX = self.effectiveNotchFloorX(for: itemScreenRect)
            var revealLease: UUID?
            var ccRevealLease: UUID?
            var suspensionLease: UUID?
            var classicOverflowRelease: (@MainActor () -> Void)?
            var targetToClick = item

            // Give WindowServer ~30ms to finish dismissing the Floating Bar panel before clicking (Ice pattern).
            try? await Task.sleep(for: .milliseconds(30))
            guard self.activationGeneration == gen && !Task.isCancelled else { return }

            if needsControlCenterReveal {
                let ccLease = self.controlCenterVisibilityService.beginTemporaryReveal(
                    bundleID: item.bundleIdentifier,
                    triggerImmediateReconcile: false
                )
                ccRevealLease = ccLease
                self.activeActivationCCRevealLease = ccLease

                if !needsAssessmentReveal {
                    // Pre-yield leftmost third-party alwaysShown items when headroom between the notch/Live Activity
                    // pill + Douhua Bar's own toggle icon and the shown items is too tight, so revealing the target
                    // never triggers macOS 27.3's `<<` overflow arrow or folds Douhua Bar's own icon away.
                    let visibleShownItems = self.items.filter {
                        !$0.isOffscreen
                            && ScreenMenuBarBounds.isOnscreen($0.bounds)
                            && (targetScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === targetScreen)
                            && !self.controlCenterVisibilityService.isBundleConcealed($0.bundleIdentifier)
                    }
                    let geometry = self.effectiveLeftBarrierAndScreenMaxX(
                        on: targetScreen,
                        referenceRightX: visibleShownItems.filter { !$0.isOffscreen && $0.bounds.width > 1.5 }.map(\.bounds.x).min()
                    )
                    let ownToggleWidthReserve: Double = (self.separatorEngine.currentBoundaries().mainToggleMinX != nil) ? 40.0 : 0.0
                    let adjustedLeftBarrierX = geometry.leftBarrierX.map { $0 + ownToggleWidthReserve }
                    self.activationTempConcealBundleIDs = NativeOverflowPlanner.computeActivationYieldBundles(
                        visibleItems: visibleShownItems,
                        targetItem: item,
                        sawSystemOverflowIndicator: self.catalogService.lastScanSawOverflowIndicator,
                        leftBarrierX: adjustedLeftBarrierX,
                        screenMaxX: geometry.screenMaxX,
                        protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(relatedTargetBundles),
                        ownBundleID: Bundle.main.bundleIdentifier
                    )

                    var ccRevealInitiatedAt = Date()
                    self.syncNativeHidingIfNeeded()
                    // Wait slightly past TrailingItemPreferredPositions's 150ms nudge cycle so MenuBarAgent materializes the live scene.
                    try? await Task.sleep(for: .milliseconds(165))
                    guard self.activationGeneration == gen && !Task.isCancelled else { return }
                    var ccMaterializedMatch = await self.pollOnscreenMatch(
                        for: item,
                        notchFloorX: notchFloorX,
                        maxAttempts: 24,
                        requiredStableChecks: 2
                    )
                    if ccMaterializedMatch == nil
                        && self.catalogService.lastScanSawOverflowIndicator
                        && NativeAssessmentHidingService.isAvailable {
                        // Item is folded behind macOS 27's `<<` overflow arrow: first try solo peek
                        // to clear `<<` without disturbing the left menu bar.
                        let concealOthers = self.allConcealableThirdPartyBundles(excludingTargetBundleID: item.bundleIdentifier)
                        if !concealOthers.isEmpty {
                            ccRevealInitiatedAt = Date()
                            classicOverflowRelease = await self.nativeHidingService.activateTemporaryPeek(
                                concealingBundleIDs: concealOthers,
                                runningBundleIDs: RunningAppCache.shared.bundleIDs,
                                ownBundleID: Bundle.main.bundleIdentifier,
                                ensuringAllowedBundleIDs: relatedTargetBundles
                            )
                            guard self.activationGeneration == gen && !Task.isCancelled else {
                                classicOverflowRelease?()
                                return
                            }
                            if let releasePeek = classicOverflowRelease {
                                self.activeActivationClassicRelease = releasePeek
                                if let match = await self.pollOnscreenMatch(
                                    for: item,
                                    notchFloorX: notchFloorX,
                                    maxAttempts: 16,
                                    requiredStableChecks: 2
                                ) {
                                    ccMaterializedMatch = match
                                } else {
                                    // Target still failed to materialize — immediately release peek so shown icons
                                    // NEVER remain wiped in the top menu bar.
                                    releasePeek()
                                    classicOverflowRelease = nil
                                    self.activeActivationClassicRelease = nil
                                }
                            }
                        }
                    }
                    // Universal fallback for macOS 27's native `<<` overflow arrow: if solo peek could not
                    // materialize the folded item (e.g. Qt/Electron/helper apps or system-icon crowding),
                    // expand the native overflow chevron directly and match left of the notch.
                    if ccMaterializedMatch == nil && self.catalogService.lastScanSawOverflowIndicator {
                        if !self.isSettingsWindowOpen && !self.isOnboardingWindowOpen {
                            self.setTemporaryAppMenusHidden(true)
                            self.activeActivationHidAppMenus = true
                            try? await Task.sleep(for: .milliseconds(60))
                        }
                        if !self.catalogService.lastOverflowIsExpanded {
                            ccRevealInitiatedAt = Date()
                            if self.catalogService.toggleSystemOverflowChevron() {
                                self.activeActivationToggledOverflow = true
                            }
                        }
                        ccMaterializedMatch = await self.pollOnscreenMatch(
                            for: item,
                            notchFloorX: notchFloorX,
                            maxAttempts: 14,
                            requiredStableChecks: 2,
                            allowLeftOfNotch: true
                        )
                    }
                    if let match = ccMaterializedMatch {
                        // On macOS 27.3+, MenuBarAgent runs a ~760ms CoreAnimation layout transition
                        // when revealing/yielding items. Skip the full 850ms wait when no yield/overflow
                        // occurred and hit-testing already succeeds; otherwise settle to 850ms before clicking.
                        let didYieldOrOverflowShift = !self.activationTempConcealBundleIDs.isEmpty
                            || classicOverflowRelease != nil
                            || self.activeActivationToggledOverflow
                        let matchPIDs = MenuBarReorderService.relatedProcessIDs(for: match)
                        let hitTestableNow = self.catalogService.isStatusItemActuallyHitTestableOnscreen(
                            match,
                            matchingPIDs: matchPIDs
                        )
                        var resolvedAfterSettle: MenuBarItemSnapshot?
                        if !didYieldOrOverflowShift && hitTestableNow {
                            try? await Task.sleep(for: .milliseconds(70))
                            guard self.activationGeneration == gen && !Task.isCancelled else { return }
                            if let freshMatch = await self.pollOnscreenMatch(
                                for: item,
                                notchFloorX: notchFloorX,
                                maxAttempts: 1,
                                requiredStableChecks: 1,
                                allowLeftOfNotch: self.activeActivationToggledOverflow
                            ), abs(freshMatch.bounds.midX - match.bounds.midX) <= 2.0 {
                                resolvedAfterSettle = freshMatch
                            }
                        }
                        if let resolvedAfterSettle {
                            targetToClick = resolvedAfterSettle
                        } else {
                            let settleTargetSeconds: TimeInterval = 0.85
                            let elapsed = Date().timeIntervalSince(ccRevealInitiatedAt)
                            if elapsed < settleTargetSeconds {
                                let remainingMs = Int(((settleTargetSeconds - elapsed) * 1000.0).rounded(.up))
                                if remainingMs > 0 {
                                    try? await Task.sleep(for: .milliseconds(remainingMs))
                                    guard self.activationGeneration == gen && !Task.isCancelled else { return }
                                }
                            }
                            if let freshPostAnimationMatch = await self.pollOnscreenMatch(
                                for: item,
                                notchFloorX: notchFloorX,
                                maxAttempts: 1,
                                requiredStableChecks: 1,
                                allowLeftOfNotch: self.activeActivationToggledOverflow
                            ) {
                                targetToClick = freshPostAnimationMatch
                            } else {
                                targetToClick = match
                            }
                        }
                    }
                    guard self.activationGeneration == gen && !Task.isCancelled else { return }
                }
            }

            if needsAssessmentReveal {
                let knownNeedsSuspension = AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: item.bundleIdentifier)
                    || (self.runtimeAllowlistRevealFailureCounts[item.bundleIdentifier] ?? 0) >= 2

                if ccRevealLease != nil && knownNeedsSuspension {
                    self.syncNativeHidingIfNeeded()
                }

                var materializedMatch: MenuBarItemSnapshot?
                if !knownNeedsSuspension {
                    let lease = self.nativeHidingService.beginTemporaryReveal(bundleID: item.bundleIdentifier, triggerImmediateReconcile: false)
                    revealLease = lease
                    self.activeActivationRevealLease = lease
                    for relatedBid in relatedTargetBundles where relatedBid != item.bundleIdentifier {
                        let extra = self.nativeHidingService.beginTemporaryReveal(bundleID: relatedBid, triggerImmediateReconcile: false)
                        self.activeActivationExtraRevealLeases.append(extra)
                    }

                    let visibleItems = self.items.filter {
                        !$0.isOffscreen
                            && ScreenMenuBarBounds.isOnscreen($0.bounds)
                            && (targetScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === targetScreen)
                            && !self.nativeHidingService.isBundleConcealed($0.bundleIdentifier)
                    }
                    let geometry = self.effectiveLeftBarrierAndScreenMaxX(
                        on: targetScreen,
                        referenceRightX: visibleItems.filter { !$0.isOffscreen && $0.bounds.width > 1.5 }.map(\.bounds.x).min()
                    )
                    self.activationTempConcealBundleIDs = NativeOverflowPlanner.computeActivationYieldBundles(
                        visibleItems: visibleItems,
                        targetItem: item,
                        sawSystemOverflowIndicator: self.catalogService.lastScanSawOverflowIndicator,
                        leftBarrierX: geometry.leftBarrierX,
                        screenMaxX: geometry.screenMaxX,
                        protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(self.activeRecentlyLaunchedBundles()),
                        ownBundleID: Bundle.main.bundleIdentifier
                    )
                    self.syncNativeHidingIfNeeded()
                    await self.nativeHidingService.waitForPendingActivation(timeoutMs: 450)
                    guard self.activationGeneration == gen && !Task.isCancelled else { return }
                    materializedMatch = await self.pollOnscreenMatch(
                        for: item,
                        notchFloorX: notchFloorX,
                        maxAttempts: 14,
                        requiredStableChecks: 2
                    )
                    guard self.activationGeneration == gen && !Task.isCancelled else { return }

                    // Stage 1.5 (Solo Peek for apps folded behind macOS 27's `<<` overflow arrow):
                    // Conceal ALL other third-party bundles so `<<` disappears completely and the target
                    // materializes on the right side of the notch before ever dropping the assertion.
                    if materializedMatch == nil && self.beginSoloPeekReveal(for: item) {
                        DiagnosticRecorder.shared.record(
                            .activation,
                            "Trying Assessment Stage 1.5 solo peek",
                            metadata: ["canonicalID": item.key.canonicalID]
                        )
                        await self.nativeHidingService.waitForPendingActivation(timeoutMs: 450)
                        guard self.activationGeneration == gen && !Task.isCancelled else { return }
                        materializedMatch = await self.pollOnscreenMatch(
                            for: item,
                            notchFloorX: notchFloorX,
                            maxAttempts: 16,
                            requiredStableChecks: 2
                        )
                        guard self.activationGeneration == gen && !Task.isCancelled else { return }
                        if materializedMatch == nil {
                            self.activeActivationUsedSoloPeek = false
                            self.nativeHidingService.clearPeekOverride(triggerImmediateReconcile: false)
                        }
                    }

                    if materializedMatch == nil {
                        self.runtimeAllowlistRevealFailureCounts[item.bundleIdentifier, default: 0] += 1
                        self.nativeHidingService.endTemporaryReveal(lease, triggerImmediateReconcile: false)
                        revealLease = nil
                        self.activeActivationRevealLease = nil
                        for extra in self.activeActivationExtraRevealLeases {
                            self.nativeHidingService.endTemporaryReveal(extra, triggerImmediateReconcile: false)
                        }
                        self.activeActivationExtraRevealLeases.removeAll()
                        self.activationTempConcealBundleIDs.removeAll()
                    } else {
                        self.runtimeAllowlistRevealFailureCounts[item.bundleIdentifier] = 0
                    }
                }

                // Stage 2 (Universal Compatibility Fallback): briefly suspend MBAssessmentModeAssertion so Qt /
                // allowlist-incompatible apps (e.g. Macs Fan Control / Setapp) materialize reliably in the status bar.
                if let match = materializedMatch {
                    targetToClick = match
                } else {
                    DiagnosticRecorder.shared.record(
                        .activation,
                        level: .warn,
                        "Falling back to Assessment Stage 2 global suspension",
                        metadata: [
                            "canonicalID": item.key.canonicalID,
                            "sawOverflow": "\(self.catalogService.lastScanSawOverflowIndicator)"
                        ]
                    )
                    let susp = self.nativeHidingService.beginGlobalSuspension(reason: "activationCompatReveal")
                    suspensionLease = susp
                    self.activeActivationSuspensionLease = susp
                    materializedMatch = await self.pollOnscreenMatch(
                        for: item,
                        notchFloorX: notchFloorX,
                        maxAttempts: 12,
                        requiredStableChecks: 2
                    )
                    guard self.activationGeneration == gen && !Task.isCancelled else { return }
                    if materializedMatch == nil && self.catalogService.lastScanSawOverflowIndicator {
                        if !self.isSettingsWindowOpen && !self.isOnboardingWindowOpen {
                            self.setTemporaryAppMenusHidden(true)
                            self.activeActivationHidAppMenus = true
                            try? await Task.sleep(for: .milliseconds(60))
                        }
                        if self.catalogService.toggleSystemOverflowChevron() {
                            self.activeActivationToggledOverflow = true
                        }
                        materializedMatch = await self.pollOnscreenMatch(
                            for: item,
                            notchFloorX: notchFloorX,
                            maxAttempts: 12,
                            requiredStableChecks: 2,
                            allowLeftOfNotch: true
                        )
                        guard self.activationGeneration == gen && !Task.isCancelled else { return }
                    }
                    if let match = materializedMatch {
                        targetToClick = match
                    }
                }
            } else if needsClassicOverflowPeek {
                let concealForPeek = self.allConcealableThirdPartyBundles(excludingTargetBundleID: item.bundleIdentifier)
                if !concealForPeek.isEmpty {
                    let runningBids = RunningAppCache.shared.bundleIDs
                    classicOverflowRelease = await self.nativeHidingService.activateTemporaryPeek(
                        concealingBundleIDs: concealForPeek,
                        runningBundleIDs: runningBids,
                        ownBundleID: Bundle.main.bundleIdentifier,
                        ensuringAllowedBundleIDs: relatedTargetBundles
                    )
                    guard self.activationGeneration == gen && !Task.isCancelled else {
                        classicOverflowRelease?()
                        return
                    }
                    if let releasePeek = classicOverflowRelease {
                        self.activeActivationClassicRelease = releasePeek
                        if let match = await self.pollOnscreenMatch(
                            for: item,
                            notchFloorX: notchFloorX,
                            maxAttempts: 16,
                            requiredStableChecks: 2
                        ) {
                            targetToClick = match
                        } else {
                            releasePeek()
                            classicOverflowRelease = nil
                            self.activeActivationClassicRelease = nil
                        }
                    }
                }
                if targetToClick.isOffscreen && self.catalogService.lastScanSawOverflowIndicator {
                    if !self.isSettingsWindowOpen && !self.isOnboardingWindowOpen {
                        self.setTemporaryAppMenusHidden(true)
                        self.activeActivationHidAppMenus = true
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                    if !self.catalogService.lastOverflowIsExpanded {
                        if self.catalogService.toggleSystemOverflowChevron() {
                            self.activeActivationToggledOverflow = true
                        }
                    }
                    if let match = await self.pollOnscreenMatch(
                        for: item,
                        notchFloorX: notchFloorX,
                        maxAttempts: 14,
                        requiredStableChecks: 2,
                        allowLeftOfNotch: true
                    ) {
                        targetToClick = match
                    }
                }
            } else if !needsControlCenterReveal && !needsAssessmentReveal && self.catalogService.lastScanSawOverflowIndicator {
                // An `alwaysShown` item may have been folded behind macOS's `<<` arrow since the last scan.
                let quickOnscreen = await self.pollOnscreenMatch(
                    for: item,
                    notchFloorX: notchFloorX,
                    maxAttempts: 1,
                    requiredStableChecks: 1
                )
                if let quickOnscreen {
                    targetToClick = quickOnscreen
                } else if self.catalogService.lastScanSawOverflowIndicator {
                    if !self.isSettingsWindowOpen && !self.isOnboardingWindowOpen {
                        self.setTemporaryAppMenusHidden(true)
                        self.activeActivationHidAppMenus = true
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                    if !self.catalogService.lastOverflowIsExpanded {
                        if self.catalogService.toggleSystemOverflowChevron() {
                            self.activeActivationToggledOverflow = true
                        }
                    }
                    if let match = await self.pollOnscreenMatch(
                        for: item,
                        notchFloorX: notchFloorX,
                        maxAttempts: 14,
                        requiredStableChecks: 2,
                        allowLeftOfNotch: true
                    ) {
                        targetToClick = match
                    }
                }
            }

            if (needsControlCenterReveal || needsAssessmentReveal || needsClassicOverflowPeek)
                && !targetToClick.isOffscreen
                && ScreenMenuBarBounds.isOnscreen(targetToClick.bounds)
                && self.liveSnapshotIfAvailable(for: targetToClick) == nil
                && self.settings.enableScreenCaptureSnapshots
                && self.isScreenRecordingGranted {
                try? await Task.sleep(for: .milliseconds(35))
                if self.activationGeneration == gen && !Task.isCancelled {
                    await self.catalogService.captureSingleOnscreenItemIfAuthorized(
                        targetToClick,
                        enabled: true,
                        allowUncachedDuringOverflow: true,
                        allowTargetedCompatDuringExpandedOverflow: self.activeActivationToggledOverflow,
                        ownStatusItemFrames: self.separatorEngine.liveVisibleStatusItemFramesInCG(),
                        rescanBoundsProvider: { [weak self] in
                            self?.catalogService.liveOnscreenBounds(for: [targetToClick]) ?? [:]
                        }
                    )
                    if self.liveSnapshotIfAvailable(for: targetToClick) != nil {
                        self.lastScanDate = Date()
                    }
                }
            }
            guard self.activationGeneration == gen && !Task.isCancelled else { return }
            let preClickPIDs = MenuBarReorderService.relatedProcessIDs(for: targetToClick)
            let preClickWindows = await MenuBarReorderService.observeActivationWindowStateAsync(for: preClickPIDs)
            guard self.activationGeneration == gen && !Task.isCancelled else { return }
            let preClickPopoverIDs = preClickWindows.popoverWindowIDs
            let preClickRegularWindowIDs = preClickWindows.desktopWindowIDs
            let preClickPopupMenuIDs = preClickWindows.popupMenuWindowIDs
            var temporarilyRevealed = false
            let ok = await self.reorderService.activateItem(
                targetToClick,
                clickKind: clickKind,
                modifierFlags: modifierFlags,
                defaultNewItemSection: self.settings.newItemsDefaultSection,
                catalog: self.catalogService,
                separatorEngine: self.separatorEngine,
                currentMode: priorMode,
                alreadyRevealedByCaller: (needsControlCenterReveal || needsAssessmentReveal || needsClassicOverflowPeek || self.activeActivationToggledOverflow),
                allowLeftOfNotch: self.activeActivationToggledOverflow
                    || self.catalogService.lastOverflowIsExpanded
                    || (!targetToClick.isOffscreen && targetToClick.bounds.x < notchFloorX)
            ) { _ in
                temporarilyRevealed = true
            }
            deliveredClickResult = ok
            guard self.activationGeneration == gen && !Task.isCancelled else { return }
            self.systemMonitor.recordManualDismiss()
            self.isTemporarilyActivatingItem = false
            DiagnosticRecorder.shared.record(
                .activation,
                level: ok ? .info : .warn,
                "activateItem click finished",
                metadata: [
                    "canonicalID": targetToClick.key.canonicalID,
                    "ok": "\(ok)",
                    "temporarilyRevealed": "\(temporarilyRevealed)",
                    "targetBounds": "\(Int(targetToClick.bounds.x)),\(Int(targetToClick.bounds.y)) \(Int(targetToClick.bounds.width))x\(Int(targetToClick.bounds.height))",
                    "usedSoloPeek": "\(self.activeActivationUsedSoloPeek)",
                    "toggledOverflow": "\(self.activeActivationToggledOverflow)",
                    "hadSuspension": "\(suspensionLease != nil)"
                ]
            )

            if !ok {
                if let releasePeek = classicOverflowRelease {
                    releasePeek()
                    classicOverflowRelease = nil
                    self.activeActivationClassicRelease = nil
                }
                if self.activeActivationUsedSoloPeek {
                    self.activeActivationUsedSoloPeek = false
                    self.nativeHidingService.clearPeekOverride(triggerImmediateReconcile: false)
                }
            }

            if temporarilyRevealed || revealLease != nil || ccRevealLease != nil || suspensionLease != nil || classicOverflowRelease != nil || self.activeActivationUsedSoloPeek || self.activeActivationToggledOverflow || self.activeActivationHidAppMenus {
                let hasGlobalPeekConceal = (classicOverflowRelease != nil || self.activeActivationUsedSoloPeek)
                let noPopupDelay = ok ? max(5.0, min(self.settings.activeProfile.autoCollapseDelay, 12.0)) : 0.8
                self.activeActivationRestoreTask = Task { @MainActor [weak selfRef = self] in
                    guard let self = selfRef else { return }
                    try? await Task.sleep(for: .milliseconds(ok ? 900 : 250))
                    var sawPopup = false
                    var closedStreak = 0
                    let startedAt = Date()
                    let maxCap = hasGlobalPeekConceal ? 12.0 : 30.0

                    while !Task.isCancelled {
                        let nowPIDs = MenuBarReorderService.relatedProcessIDs(for: targetToClick)
                        let inMenuBar = ScreenMenuBarBounds.isAppKitPointInMenuBar(NSEvent.mouseLocation, bandHeight: 44.0)
                        let nowWindows = await MenuBarReorderService.observeActivationWindowStateAsync(for: nowPIDs)
                        guard !Task.isCancelled else { break }
                        let hasNewStatusPopover = !nowWindows.popoverWindowIDs.subtracting(preClickPopoverIDs).isEmpty
                        let hasNewPopupMenu = !nowWindows.popupMenuWindowIDs.subtracting(preClickPopupMenuIDs).isEmpty
                        let hasNewRegularWindow = !nowWindows.desktopWindowIDs.subtracting(preClickRegularWindowIDs).isEmpty
                        let isOpen = hasNewStatusPopover || hasNewPopupMenu

                        if isOpen {
                            sawPopup = true
                            closedStreak = 0
                        } else if sawPopup {
                            if !inMenuBar {
                                closedStreak += 1
                                if closedStreak >= 2 {
                                    break
                                }
                            }
                        } else if hasNewRegularWindow {
                            if Date().timeIntervalSince(startedAt) >= 1.4 && !inMenuBar {
                                break
                            }
                        } else {
                            if Date().timeIntervalSince(startedAt) >= noPopupDelay && !inMenuBar {
                                break
                            }
                        }

                        if Date().timeIntervalSince(startedAt) >= maxCap {
                            break
                        }

                        try? await Task.sleep(for: .milliseconds(250))
                    }

                    guard !Task.isCancelled else { return }
                    self.activeActivationRestoreTask = nil
                    self.cleanupPendingActivationReveal(syncImmediately: true)
                    if self.displayMode == priorMode && !self.isReordering && !self.separatorEngine.isNativeHidingActive {
                        self.separatorEngine.applyMode(priorMode)
                        self.setTemporaryAppMenusHidden(false)
                    }
                    await self.refreshCatalog(captureSnapshots: false)
                }
            } else {
                self.cleanupPendingActivationReveal(syncImmediately: false)
            }

            if !ok && !self.isAccessibilityGranted {
                self.statusBannerMessage = "\(item.displayName): \(self.l10n.accessibilityCardDesc)"
            }
        }
    }

    private func clearLaunchProtection(forBundleID bundleID: String) {
        guard !bundleID.isEmpty else { return }
        recentlyLaunchedBundleIDs.removeValue(forKey: bundleID)
        if let parent = BundleIdentityMatcher.parentBundleIdentifier(for: bundleID) {
            recentlyLaunchedBundleIDs.removeValue(forKey: parent)
        } else {
            recentlyLaunchedBundleIDs.removeValue(forKey: "\(bundleID).helper")
        }
    }

    /// All non-system items currently visible onscreen on the top menu bar (for Floating Bar quick-hide menu).
    var currentlyVisibleThirdPartyShownItems: [MenuBarItemSnapshot] {
        let ownBid = Bundle.main.bundleIdentifier
        return items.filter {
            !$0.isOffscreen
                && !$0.isSystemItem
                && ScreenMenuBarBounds.isOnscreen($0.bounds)
                && $0.bundleIdentifier != ownBid
                && !nativeHidingService.isBundleConcealed($0.bundleIdentifier)
                && !controlCenterVisibilityService.isBundleConcealed($0.bundleIdentifier)
        }.sorted { $0.bounds.x > $1.bounds.x }
    }

    /// Non-system running items ordered for quick-hide toggle in `•••` menu.
    var quickManageThirdPartyItems: [MenuBarItemSnapshot] {
        let ownBid = Bundle.main.bundleIdentifier
        return items.filter {
            !$0.isSystemItem && $0.bundleIdentifier != ownBid
        }.sorted {
            if ($0.section == .alwaysShown) != ($1.section == .alwaysShown) {
                return $0.section == .alwaysShown
            }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    func toggleQuickHide(for item: MenuBarItemSnapshot) {
        let nextSection: MenuBarSection = (item.section == .alwaysShown) ? .hidden : .alwaysShown
        moveItem(item, to: nextSection)
    }

    func setNewItemsDefaultSection(_ section: MenuBarSection) {
        settings.newItemsDefaultSection = (section == .alwaysHidden) ? .hidden : section
        saveSettings()
    }

    private func handleOptionRightClickOnMenuBar(at appKitPoint: NSPoint) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
        guard primaryHeight > 0 else { return }
        let cgPoint = CGPoint(x: appKitPoint.x, y: primaryHeight - appKitPoint.y)
        guard let hit = items.first(where: {
            !$0.isOffscreen
                && !$0.isSystemItem
                && $0.section == .alwaysShown
                && $0.bounds.cgRect.insetBy(dx: -4, dy: -6).contains(cgPoint)
        }) else {
            return
        }
        moveItem(hit, to: .hidden)
    }

    private func isUsingClassicFallback(forBundleID bundleID: String?) -> Bool {
        switch effectiveHidingEngine {
        case .classicSpacer:
            return true
        case .controlCenterNative:
            if controlCenterVisibilityService.lastErrorDescription != nil || !separatorEngine.isNativeHidingActive {
                return true
            }
            if let bundleID, !bundleID.isEmpty,
               controlCenterVisibilityService.unmatchedHiddenBundleIDs.contains(bundleID.lowercased()) {
                return true
            }
            return false
        case .assessmentMode:
            return nativeHidingService.lastErrorDescription != nil || !separatorEngine.isNativeHidingActive
        }
    }

    func moveItem(_ item: MenuBarItemSnapshot, to targetSection: MenuBarSection) {
        DiagnosticRecorder.shared.record(
            .reorder,
            "moveItem requested",
            metadata: [
                "canonicalID": item.key.canonicalID,
                "from": item.section.rawValue,
                "to": targetSection.rawValue,
                "engine": effectiveHidingEngine.rawValue,
                "classicFallback": "\(isUsingClassicFallback(forBundleID: item.bundleIdentifier))"
            ]
        )
        invalidateCatalogScanDetectors()
        catalogService.invalidateCaptureGeneration()
        let moveRelatedPIDs = MenuBarReorderService.relatedProcessIDs(for: item)
        if moveRelatedPIDs.isEmpty {
            catalogService.invalidateKnownEmptyPIDs()
        } else {
            catalogService.invalidateKnownEmptyPIDs(for: moveRelatedPIDs)
        }
        let previousSavedSection = settings.activeProfile.itemSections[item.key.canonicalID]
        updateProfileRule(for: item.key, section: targetSection)

        if effectiveHidingEngine != .classicSpacer && !item.isSystemItem && !isUsingClassicFallback(forBundleID: item.bundleIdentifier) {
            if targetSection == .alwaysShown {
                automaticOverflowBundleIDs.remove(item.bundleIdentifier)
                recentlyLaunchedBundleIDs[item.bundleIdentifier] = Date()
            } else {
                clearLaunchProtection(forBundleID: item.bundleIdentifier)
                clearLaunchGlyphCaptureGrace(forBundleID: item.bundleIdentifier)
                grantConcealmentTransitionGrace(forBundles: [item.bundleIdentifier], duration: 1.5)
            }

            let needsPreHideCapture = (targetSection != .alwaysShown)
                && !item.isOffscreen
                && liveSnapshotIfAvailable(for: item) == nil
                && settings.enableScreenCaptureSnapshots
                && isScreenRecordingGranted

            if needsPreHideCapture {
                statusBannerMessage = "✓ \(item.displayName) → \(l10n.sectionTitle(targetSection))"
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.catalogService.refreshSnapshotsIfAuthorized(
                        for: [item],
                        enabled: true,
                        watchConfig: self.settings.showForUpdates,
                        forceRecapture: true,
                        ownStatusItemFrames: self.separatorEngine.liveVisibleStatusItemFramesInCG(),
                        rescanBoundsProvider: { [weak self] in
                            self?.catalogService.liveOnscreenBounds(for: [item]) ?? [:]
                        }
                    )
                    self.recomputeAutomaticOverflowIfNeeded()
                    self.syncNativeHidingIfNeeded()
                    if self.isUsingClassicFallback(forBundleID: item.bundleIdentifier) {
                        self.performPhysicalMoveTask(item: item, to: targetSection, previousSavedSection: previousSavedSection)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(920))
                    await self.refreshCatalog(captureSnapshots: true)
                }
                return
            }

            recomputeAutomaticOverflowIfNeeded()
            syncNativeHidingIfNeeded()
            if isUsingClassicFallback(forBundleID: item.bundleIdentifier) {
                performPhysicalMoveTask(item: item, to: targetSection, previousSavedSection: previousSavedSection)
                return
            }
            statusBannerMessage = "✓ \(item.displayName) → \(l10n.sectionTitle(targetSection))"
            Task {
                try? await Task.sleep(for: .milliseconds(920))
                await refreshCatalog(captureSnapshots: true)
            }
            return
        }

        performPhysicalMoveTask(item: item, to: targetSection, previousSavedSection: previousSavedSection)
    }

    @discardableResult
    private func enqueueReorder(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = reorderTail
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        reorderTail = task
        return task
    }

    private func performPhysicalMoveTask(
        item: MenuBarItemSnapshot,
        to targetSection: MenuBarSection,
        previousSavedSection: MenuBarSection?
    ) {
        enqueueReorder { [weak self] in
            guard let self else { return }
            isReordering = true
            let nativeLease = (effectiveHidingEngine == .assessmentMode && nativeHidingService.isAssertionActive)
                ? nativeHidingService.beginGlobalSuspension(reason: "moveItem")
                : nil
            let ccLease = (effectiveHidingEngine == .controlCenterNative && controlCenterVisibilityService.isActive)
                ? controlCenterVisibilityService.beginGlobalSuspension(reason: "moveItem")
                : nil
            var activeNativeLease = nativeLease
            var activeCCLease = ccLease
            defer {
                isReordering = false
                if let l = activeNativeLease {
                    nativeHidingService.endGlobalSuspension(l)
                }
                if let l = activeCCLease {
                    controlCenterVisibilityService.endGlobalSuspension(l)
                }
                syncNativeHidingIfNeeded()
            }

            if activeNativeLease != nil || activeCCLease != nil {
                separatorEngine.isNativeHidingActive = false
                try? await Task.sleep(for: .milliseconds(160))
            }

            let priorMode = displayMode
            let outcome = await reorderService.moveItem(
                item,
                to: targetSection,
                catalog: catalogService,
                separatorEngine: separatorEngine,
                activeProfile: settings.activeProfile,
                systemMenuBarPrefs: systemMenuBarPrefs
            )

            let nativeSectionOnlySuccess = !isUsingClassicFallback(forBundleID: item.bundleIdentifier) && !item.isSystemItem
            switch outcome {
            case .success:
                if hasMenuBarPlistAccess {
                    _ = systemMenuBarPrefs.syncDividerPreferredPositionsToPlist()
                }
                statusBannerMessage = "✓ \(item.displayName) → \(l10n.sectionTitle(targetSection))"
            case .needsAccessibilityPermission:
                statusBannerMessage = "\(item.displayName) → \(l10n.sectionTitle(targetSection)) (\(l10n.notGrantedLabel))"
                onRequestShowPermissionHUD?(.accessibility)
            case .itemPinnedBySystem:
                restoreProfileRule(for: item.key, previous: previousSavedSection)
                statusBannerMessage = "🔒 \(item.displayName)"
            case .boundsUnavailable, .dragDidNotMove:
                if nativeSectionOnlySuccess {
                    statusBannerMessage = "✓ \(item.displayName) → \(l10n.sectionTitle(targetSection))"
                } else {
                    restoreProfileRule(for: item.key, previous: previousSavedSection)
                    statusBannerMessage = "⚠ \(item.displayName)"
                }
            }

            if let l = activeNativeLease {
                activeNativeLease = nil
                nativeHidingService.endGlobalSuspension(l)
            }
            if let l = activeCCLease {
                activeCCLease = nil
                controlCenterVisibilityService.endGlobalSuspension(l)
            }
            syncNativeHidingIfNeeded()
            separatorEngine.applySettings(settings, mode: priorMode, focusMode: isFocusModeActive)
            isReordering = false
            try? await Task.sleep(for: .milliseconds(220))
            await refreshCatalog(captureSnapshots: true)
        }
    }

    private func shiftProfileItemOrder(for item: MenuBarItemSnapshot, towardLeft: Bool) -> Bool {
        guard let pIdx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else {
            return false
        }
        var sectionItems = settings.profiles[pIdx].sortItems(items.filter { $0.section == item.section })
        guard let currentIndex = sectionItems.firstIndex(where: { $0.key.canonicalID == item.key.canonicalID }) else {
            return false
        }
        let targetIndex = towardLeft ? currentIndex - 1 : currentIndex + 1
        guard targetIndex >= 0 && targetIndex < sectionItems.count else {
            return false
        }
        sectionItems.swapAt(currentIndex, targetIndex)
        let newSectionIDs = sectionItems.map(\.key.canonicalID)
        let sectionIDSet = Set(newSectionIDs)
        let otherIDs = settings.profiles[pIdx].itemOrder.filter { !sectionIDSet.contains($0) }
        settings.profiles[pIdx].itemOrder = otherIDs + newSectionIDs
        saveSettings()
        return true
    }

    private func updateProfileItemOrder(moving draggedCanonicalID: String, ontoTarget targetCanonicalID: String, in targetSection: MenuBarSection) {
        guard let pIdx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else {
            return
        }
        var sectionItems = settings.profiles[pIdx].sortItems(
            items.filter { $0.section == targetSection || $0.key.canonicalID == draggedCanonicalID }
        )
        guard let fromIdx = sectionItems.firstIndex(where: { $0.key.canonicalID == draggedCanonicalID }),
              let toIdx = sectionItems.firstIndex(where: { $0.key.canonicalID == targetCanonicalID }),
              fromIdx != toIdx else {
            return
        }
        let moved = sectionItems.remove(at: fromIdx)
        sectionItems.insert(moved, at: toIdx)
        let newSectionIDs = sectionItems.map(\.key.canonicalID)
        let sectionIDSet = Set(newSectionIDs)
        let otherIDs = settings.profiles[pIdx].itemOrder.filter { !sectionIDSet.contains($0) }
        settings.profiles[pIdx].itemOrder = otherIDs + newSectionIDs
        saveSettings()
    }

    func shiftItemWithinSection(_ item: MenuBarItemSnapshot, towardLeft: Bool) {
        let previousItemOrder = settings.activeProfile.itemOrder
        let didUpdateOrder = shiftProfileItemOrder(for: item, towardLeft: towardLeft)
        // In macOS 27 Native Mode, hidden/concealed items have no live menu bar window ID to drag;
        // persisting `itemOrder` updates Floating Bar & Organizer instantaneously without flashing the menu bar.
        if effectiveHidingEngine != .classicSpacer && (item.section != .alwaysShown || item.isOffscreen) {
            if didUpdateOrder {
                statusBannerMessage = "✓ \(item.displayName)"
            }
            return
        }
        enqueueReorder { [weak self] in
            guard let self else { return }
            isReordering = true
            let nativeLease = (effectiveHidingEngine == .assessmentMode && nativeHidingService.isAssertionActive)
                ? nativeHidingService.beginGlobalSuspension(reason: "shiftItem")
                : nil
            let ccLease = (effectiveHidingEngine == .controlCenterNative && controlCenterVisibilityService.isActive)
                ? controlCenterVisibilityService.beginGlobalSuspension(reason: "shiftItem")
                : nil
            var activeNativeLease = nativeLease
            var activeCCLease = ccLease
            defer {
                isReordering = false
                if let l = activeNativeLease {
                    nativeHidingService.endGlobalSuspension(l)
                }
                if let l = activeCCLease {
                    controlCenterVisibilityService.endGlobalSuspension(l)
                }
                syncNativeHidingIfNeeded()
            }

            if activeNativeLease != nil || activeCCLease != nil {
                separatorEngine.isNativeHidingActive = false
                try? await Task.sleep(for: .milliseconds(180))
            }

            let priorMode = displayMode
            let liveItems: [MenuBarItemSnapshot] = (activeNativeLease != nil || activeCCLease != nil)
                ? await catalogService.scanMenuBarItems(
                    boundaries: separatorEngine.currentBoundaries(),
                    ownWindowNumbers: separatorEngine.ownStatusWindowNumbers(),
                    profile: settings.activeProfile,
                    ignoreDividerGeometryForSavedRules: false,
                    defaultSectionForUnsaved: settings.newItemsDefaultSection
                )
                : items
            let resolvedItem = liveItems.first(where: { $0.key.canonicalID == item.key.canonicalID })
                ?? liveItems.first(where: { !$0.isOffscreen && $0.bundleIdentifier == item.bundleIdentifier })
                ?? item

            let outcome = await reorderService.shiftItemWithinSection(
                resolvedItem,
                towardLeft: towardLeft,
                allItems: liveItems,
                catalog: catalogService,
                separatorEngine: separatorEngine,
                activeProfile: settings.activeProfile
            )

            @MainActor func rollbackItemOrderIfNeeded() {
                if didUpdateOrder,
                   let pIdx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) {
                    settings.profiles[pIdx].itemOrder = previousItemOrder
                    saveSettings()
                }
            }

            switch outcome {
            case .success:
                if hasMenuBarPlistAccess {
                    _ = systemMenuBarPrefs.syncDividerPreferredPositionsToPlist()
                }
                statusBannerMessage = "✓ \(item.displayName)"
            case .needsAccessibilityPermission:
                rollbackItemOrderIfNeeded()
                onRequestShowPermissionHUD?(.accessibility)
            case .itemPinnedBySystem:
                rollbackItemOrderIfNeeded()
                statusBannerMessage = "🔒 \(item.displayName)"
            case .boundsUnavailable, .dragDidNotMove:
                rollbackItemOrderIfNeeded()
                statusBannerMessage = "⚠ \(item.displayName)"
            }

            if let l = activeNativeLease {
                activeNativeLease = nil
                nativeHidingService.endGlobalSuspension(l)
            }
            if let l = activeCCLease {
                activeCCLease = nil
                controlCenterVisibilityService.endGlobalSuspension(l)
            }
            syncNativeHidingIfNeeded()
            separatorEngine.applySettings(settings, mode: priorMode, focusMode: isFocusModeActive)
            isReordering = false
            try? await Task.sleep(for: .milliseconds(180))
            await refreshCatalog(captureSnapshots: true)
        }
    }

    /// Directly reorders two items relative to each other (e.g. drag inside Floating Bar without Cmd key).
    func moveItemDirectOrder(draggedID: String, ontoTargetID targetID: String) {
        guard draggedID != targetID,
              let dragged = items.first(where: { $0.key.canonicalID == draggedID || $0.id == draggedID }),
              let target = items.first(where: { $0.key.canonicalID == targetID || $0.id == targetID }) else {
            return
        }
        let previousOrdered = settings.activeProfile.sortItems(items.filter { $0.section == dragged.section })
        let prevDraggedPos = previousOrdered.firstIndex(where: { $0.key.canonicalID == dragged.key.canonicalID }) ?? 0
        let prevTargetPos = previousOrdered.firstIndex(where: { $0.key.canonicalID == target.key.canonicalID }) ?? 0
        updateProfileItemOrder(
            moving: dragged.key.canonicalID,
            ontoTarget: target.key.canonicalID,
            in: target.section
        )
        if dragged.section != target.section {
            moveItem(dragged, to: target.section)
        } else if effectiveHidingEngine == .classicSpacer || (!dragged.isOffscreen && dragged.section == .alwaysShown) {
            let towardLeft = prevDraggedPos > prevTargetPos
            enqueueReorder { [weak self] in
                guard let self else { return }
                isReordering = true
                defer { isReordering = false }
                let priorMode = displayMode
                _ = await reorderService.shiftItemWithinSection(
                    dragged,
                    towardLeft: towardLeft,
                    allItems: items,
                    catalog: catalogService,
                    separatorEngine: separatorEngine,
                    activeProfile: settings.activeProfile
                )
                separatorEngine.applySettings(settings, mode: priorMode, focusMode: isFocusModeActive)
                isReordering = false
                try? await Task.sleep(for: .milliseconds(180))
                await refreshCatalog(captureSnapshots: true)
            }
        } else {
            statusBannerMessage = "✓ \(dragged.displayName)"
        }
    }

    func confirmAndApplySmartOrganization() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.confirmSmartOrganizeTitle
        alert.informativeText = l10n.confirmSmartOrganizeMessage
        alert.addButton(withTitle: l10n.confirmActionBtn)
        alert.addButton(withTitle: l10n.cancelBtn)
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            applySmartOrganization()
        }
    }

    func applySmartOrganization() {
        _ = try? store.saveRollingSnapshot(settingsSnapshotForPersistence())
        refreshSnapshots()
        invalidateCatalogScanDetectors()
        catalogService.invalidateCaptureGeneration()
        catalogService.invalidateKnownEmptyPIDs()
        enqueueReorder { [weak self] in
            guard let self else { return }
            isReordering = true
            var activeNativeLease = (effectiveHidingEngine == .assessmentMode && nativeHidingService.isAssertionActive)
                ? nativeHidingService.beginGlobalSuspension(reason: "smartOrganize")
                : nil
            var activeCCLease = (effectiveHidingEngine == .controlCenterNative && controlCenterVisibilityService.isActive)
                ? controlCenterVisibilityService.beginGlobalSuspension(reason: "smartOrganize")
                : nil
            defer {
                isReordering = false
                if let l = activeNativeLease {
                    nativeHidingService.endGlobalSuspension(l)
                }
                if let l = activeCCLease {
                    controlCenterVisibilityService.endGlobalSuspension(l)
                }
                syncNativeHidingIfNeeded()
            }

            if activeNativeLease != nil || activeCCLease != nil {
                separatorEngine.isNativeHidingActive = false
            }

            let priorMode = displayMode
            separatorEngine.applyMode(.allExpandedForOrganizing)
            try? await Task.sleep(for: .milliseconds(160))
            await refreshCatalog(captureSnapshots: false)

            let itemsSnapshot = items
            var changedMoves: [(item: MenuBarItemSnapshot, target: MenuBarSection)] = []
            if let pIdx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) {
                for item in itemsSnapshot {
                    let recommended = LayoutClassifier.recommendedSection(
                        bundleIdentifier: item.bundleIdentifier,
                        title: item.displayName
                    )
                    settings.profiles[pIdx].itemSections[item.key.canonicalID] = recommended
                    if item.section != recommended && item.isMovable && isAccessibilityGranted {
                        changedMoves.append((item, recommended))
                    }
                }
                saveSettings()
            }

            for move in changedMoves {
                if effectiveHidingEngine == .classicSpacer || isUsingClassicFallback(forBundleID: move.item.bundleIdentifier) {
                    _ = await reorderService.moveItem(
                        move.item,
                        to: move.target,
                        catalog: catalogService,
                        separatorEngine: separatorEngine,
                        activeProfile: settings.activeProfile,
                        systemMenuBarPrefs: systemMenuBarPrefs
                    )
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }

            let targetMode: SeparatorDisplayMode = settings.activeProfile.preferFloatingBar
                ? .collapsed
                : priorMode
            displayMode = targetMode
            if let l = activeNativeLease {
                activeNativeLease = nil
                nativeHidingService.endGlobalSuspension(l)
            }
            if let l = activeCCLease {
                activeCCLease = nil
                controlCenterVisibilityService.endGlobalSuspension(l)
            }
            syncNativeHidingIfNeeded()
            separatorEngine.applySettings(settings, mode: targetMode, focusMode: isFocusModeActive)
            isReordering = false
            try? await Task.sleep(for: .milliseconds(220))
            await refreshCatalog(captureSnapshots: true)
            statusBannerMessage = "✓ \(l10n.smartOrganizeBtn)"
        }
    }

    func switchProfile(to profileId: UUID) {
        guard let targetProfile = settings.profiles.first(where: { $0.id == profileId }) else { return }
        cancelShowForUpdatesReveal(restoreHiding: false)
        isFocusModeActive = false
        preFocusMode = nil
        automaticOverflowBundleIDs.removeAll()
        isOverflowCollapsed = false
        crowdingDebouncer.resetPending()
        attemptedDriftHealBundlesForCurrentCycle.removeAll()
        invalidateCatalogScanDetectors()
        catalogService.invalidateKnownEmptyPIDs()
        controlCenterVisibilityService.invalidateCachedHiddenState()

        settings.activeProfileId = profileId
        if !targetProfile.preferFloatingBar && !targetProfile.autoCollapseEnabled {
            onRequestHideFloatingBar?()
            isFloatingBarVisible = false
            displayMode = .hiddenExpandedInline
        } else if targetProfile.preferFloatingBar && settings.startCollapsedOnLaunch && displayMode != .collapsed {
            displayMode = .collapsed
        }
        let saved = saveSettings()
        scheduleAutoCollapseIfNeeded()
        if saved {
            statusBannerMessage = "\(l10n.menuSwitchProfile): \(settings.activeProfile.name)"
        }

        Task {
            await applyProfileLayoutRulesIfPossible()
        }
    }

    func exportConfiguration(to url: URL) {
        do {
            try store.exportSettings(settingsSnapshotForPersistence(), to: url)
            statusBannerMessage = "✓ \(l10n.exportProfilesBtn)"
        } catch {
            statusBannerMessage = "⚠ \(error.localizedDescription)"
        }
    }

    func importConfiguration(from url: URL) {
        do {
            let imported = try store.importSettings(from: url)
            _ = try? store.saveRollingSnapshot(settingsSnapshotForPersistence())
            refreshSnapshots()
            triggerSavedStates.removeAll()
            self.settings = imported
            migrateLegacyVolatileKeysIfNeeded()
            self.runtimeItemClickCounts = self.settings.itemClickCounts
            let saved = saveSettings()
            DiagnosticRecorder.shared.setEnabled(self.settings.diagnosticCaptureEnabled)
            refreshDiagnosticCaptureStatus()
            if saved {
                statusBannerMessage = "✓ \(l10n.importProfilesBtn)"
            }
            Task { await applyProfileLayoutRulesIfPossible() }
        } catch {
            statusBannerMessage = "⚠ \(error.localizedDescription)"
        }
    }

    private func applyProfileLayoutRulesIfPossible() async {
        if effectiveHidingEngine != .classicSpacer {
            syncNativeHidingIfNeeded()
            separatorEngine.applyMode(displayMode)
            await refreshCatalog(captureSnapshots: false)
            syncNativeHidingIfNeeded()
            try? await Task.sleep(for: .milliseconds(240))
            invalidateCatalogScanDetectors()
            await refreshCatalog(captureSnapshots: true)
            return
        }
        guard isAccessibilityGranted, settings.layoutMode == .live else {
            await refreshCatalog(captureSnapshots: true)
            return
        }
        let rules = settings.activeProfile.itemSections
        guard !rules.isEmpty else {
            await refreshCatalog(captureSnapshots: true)
            return
        }

        await enqueueReorder { [weak self] in
            guard let self else { return }
            self.isReordering = true
            defer { self.isReordering = false }
            let priorMode = self.displayMode
            for item in self.items {
                if let desired = rules[item.key.canonicalID], desired != item.section, item.isMovable {
                    _ = await self.reorderService.moveItem(
                        item,
                        to: desired,
                        catalog: self.catalogService,
                        separatorEngine: self.separatorEngine,
                        activeProfile: self.settings.activeProfile,
                        systemMenuBarPrefs: self.systemMenuBarPrefs
                    )
                }
            }
            self.separatorEngine.applyMode(priorMode)
            self.isReordering = false
            await self.refreshCatalog(captureSnapshots: true)
        }.value
    }

    func updateProfileRule(for key: MenuBarItemKey, section: MenuBarSection) {
        guard let idx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else { return }
        let excludedSystemBundles: Set<String> = [
            "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.MenuBarAgent"
        ]
        if effectiveHidingEngine != .classicSpacer && !excludedSystemBundles.contains(key.bundleIdentifier) {
            let targetCanonical = MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: key.canonicalID)
            let bid = key.bundleIdentifier
            let staleInstSaved = settings.profiles[idx].itemSections.keys.filter { existingKey in
                existingKey != targetCanonical
                    && MenuBarIdentityReconciler.isMultiInstanceCanonicalID(existingKey)
                    && MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: existingKey).caseInsensitiveCompare(bid) == .orderedSame
            }
            for s in staleInstSaved {
                settings.profiles[idx].itemSections.removeValue(forKey: s)
            }
            if !MenuBarIdentityReconciler.isMultiSlotCanonicalID(targetCanonical) {
                let matchingItemCount = items.filter {
                    $0.bundleIdentifier.caseInsensitiveCompare(bid) == .orderedSame
                        && !MenuBarIdentityReconciler.isMultiInstanceCanonicalID($0.key.canonicalID)
                }.count
                if matchingItemCount <= 1 {
                    let staleSaved = settings.profiles[idx].itemSections.keys.filter { existingKey in
                        existingKey != targetCanonical
                            && !MenuBarIdentityReconciler.isMultiSlotCanonicalID(existingKey)
                            && MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: existingKey).caseInsensitiveCompare(bid) == .orderedSame
                    }
                    for s in staleSaved {
                        settings.profiles[idx].itemSections.removeValue(forKey: s)
                    }
                    let staleCached = lastKnownItemsByCanonicalKey.keys.filter { existingKey in
                        existingKey != targetCanonical
                            && !MenuBarIdentityReconciler.isMultiSlotCanonicalID(existingKey)
                            && MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: existingKey).caseInsensitiveCompare(bid) == .orderedSame
                    }
                    for s in staleCached {
                        lastKnownItemsByCanonicalKey.removeValue(forKey: s)
                    }
                }
            }
            settings.profiles[idx].itemSections[targetCanonical] = section
            for k in Array(lastKnownItemsByCanonicalKey.keys) {
                guard let cached = lastKnownItemsByCanonicalKey[k],
                      cached.bundleIdentifier.caseInsensitiveCompare(bid) == .orderedSame,
                      k == targetCanonical || MenuBarIdentityReconciler.isMultiInstanceCanonicalID(k) else {
                    continue
                }
                lastKnownItemsByCanonicalKey[k]?.section = section
            }
            for i in items.indices where items[i].bundleIdentifier.caseInsensitiveCompare(bid) == .orderedSame {
                let cid = items[i].key.canonicalID
                if cid == targetCanonical || MenuBarIdentityReconciler.isMultiInstanceCanonicalID(cid) {
                    items[i].section = section
                }
            }
            saveSettings()
            return
        }
        if !MenuBarIdentityReconciler.isMultiSlotCanonicalID(key.canonicalID) {
            let bid = key.bundleIdentifier
            let matchingItemCount = items.filter { $0.bundleIdentifier == bid }.count
            if !excludedSystemBundles.contains(bid) && matchingItemCount <= 1 {
                let staleSaved = settings.profiles[idx].itemSections.keys.filter { existingKey in
                    existingKey != key.canonicalID
                        && !MenuBarIdentityReconciler.isMultiSlotCanonicalID(existingKey)
                        && MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: existingKey) == bid
                }
                for s in staleSaved {
                    settings.profiles[idx].itemSections.removeValue(forKey: s)
                }
                let staleCached = lastKnownItemsByCanonicalKey.keys.filter { existingKey in
                    existingKey != key.canonicalID
                        && !MenuBarIdentityReconciler.isMultiSlotCanonicalID(existingKey)
                        && MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: existingKey) == bid
                }
                for s in staleCached {
                    lastKnownItemsByCanonicalKey.removeValue(forKey: s)
                }
            }
        }
        settings.profiles[idx].itemSections[key.canonicalID] = section
        lastKnownItemsByCanonicalKey[key.canonicalID]?.section = section
        saveSettings()
    }

    private func restoreProfileRule(for key: MenuBarItemKey, previous: MenuBarSection?) {
        guard let idx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else { return }
        if let previous {
            settings.profiles[idx].itemSections[key.canonicalID] = previous
        } else {
            settings.profiles[idx].itemSections.removeValue(forKey: key.canonicalID)
        }
        saveSettings()
    }

    func scheduleSave(delayMs: Int = 300) {
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            self.saveDebounceTask = nil
            self.saveSettings()
        }
    }

    private func schedulePostTransitionSnapshotRefresh(delayMs: Int = 950) {
        postTransitionSnapshotTask?.cancel()
        postTransitionSnapshotTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self, !self.isReordering else { return }
            await self.refreshCatalog(captureSnapshots: self.isAnySnapshotUIOpen)
        }
    }

    func confirmAndDeleteProfile(id: UUID) {
        guard settings.profiles.count > 1,
              let profile = settings.profiles.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.confirmDeleteProfileTitle
        alert.informativeText = l10n.confirmDeleteProfileMessage(profile.name)
        alert.addButton(withTitle: l10n.confirmActionBtn)
        alert.addButton(withTitle: l10n.cancelBtn)
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        _ = try? store.saveRollingSnapshot(settingsSnapshotForPersistence())
        refreshSnapshots()
        let wasActive = (settings.activeProfileId == id)
        settings.profiles.removeAll { $0.id == id }
        settings.triggers.removeAll { trigger in
            if case .switchProfile(let targetID) = trigger.action {
                return targetID == id
            }
            return false
        }
        if wasActive, let fallback = settings.profiles.first {
            switchProfile(to: fallback.id)
        } else {
            saveSettings()
        }
    }

    func currentItemClickCounts() -> [String: Int] {
        runtimeItemClickCounts
    }

    func settingsSnapshotForPersistence() -> DouhuaBarSettings {
        var copy = settings
        copy.itemClickCounts = runtimeItemClickCounts
        return copy
    }

    private func recordItemClickCountIncrement(for canonicalID: String) {
        runtimeItemClickCounts[canonicalID, default: 0] &+= 1
        clickCountsPersistTask?.cancel()
        clickCountsPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, let self else { return }
            self.clickCountsPersistTask = nil
            let snapshot = self.settingsSnapshotForPersistence()
            self.store.saveAsync(snapshot) { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.statusBannerMessage = self.l10n.saveFailed(error.localizedDescription)
                }
            }
        }
    }

    @discardableResult
    func saveSettings() -> Bool {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        clickCountsPersistTask?.cancel()
        clickCountsPersistTask = nil
        settings.useNativeMacOS27Hiding = (settings.hidingEngine != .classicSpacer)
        let current = settings
        let prev = lastAppliedSettings
        lastAppliedSettings = current

        let snapshot = settingsSnapshotForPersistence()
        store.saveAsync(snapshot) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.statusBannerMessage = self.l10n.saveFailed(error.localizedDescription)
            }
        }

        let languageChanged = prev.map { $0.language != current.language } ?? true
        if languageChanged {
            catalogService.currentL10n = l10n
            toppingsService.currentL10n = l10n
        }

        let overflowChanged = prev.map { $0.enableOverflowProtection != current.enableOverflowProtection } ?? false
        if overflowChanged && !current.enableOverflowProtection {
            recomputeAutomaticOverflowIfNeeded()
        }

        let hidingChanged = prev.map {
            $0.hidingEngine != current.hidingEngine
                || $0.useNativeMacOS27Hiding != current.useNativeMacOS27Hiding
                || $0.hideShownItemsWhenRevealingHidden != current.hideShownItemsWhenRevealingHidden
                || $0.enableOverflowProtection != current.enableOverflowProtection
                || $0.newItemsDefaultSection != current.newItemsDefaultSection
                || $0.activeProfileId != current.activeProfileId
                || $0.activeProfile.itemSections != current.activeProfile.itemSections
        } ?? true
        if hidingChanged {
            syncNativeHidingIfNeeded()
        }

        let separatorChanged = prev.map {
            $0.language != current.language
                || $0.hidingEngine != current.hidingEngine
                || $0.mainIconStyle != current.mainIconStyle
                || $0.customMainIconText != current.customMainIconText
                || $0.hideMainStatusIcon != current.hideMainStatusIcon
                || $0.spacers != current.spacers
                || $0.activeProfileId != current.activeProfileId
                || $0.profiles.map(\.id) != current.profiles.map(\.id)
                || $0.profiles.map(\.name) != current.profiles.map(\.name)
                || $0.activeProfile.groups != current.activeProfile.groups
                || $0.activeProfile.itemSections.values.contains(.alwaysHidden) != current.activeProfile.itemSections.values.contains(.alwaysHidden)
        } ?? true
        if separatorChanged {
            separatorEngine.applySettings(current, mode: displayMode, focusMode: isFocusModeActive)
        }

        let toppingsChanged = prev.map { $0.enabledToppings != current.enabledToppings } ?? true
        if toppingsChanged {
            toppingsService.syncEnabledToppings(current.enabledToppings)
        }

        let notchIslandChanged = prev.map {
            $0.enabledToppings != current.enabledToppings
                || $0.showNotchIsland != current.showNotchIsland
                || $0.language != current.language
                || $0.floatingBarTheme != current.floatingBarTheme
                || $0.floatingBarTintHex != current.floatingBarTintHex
        } ?? true
        if notchIslandChanged {
            onRequestSyncToppingsIsland?()
        }

        let floatingBarChanged = prev.map {
            $0.floatingBarTheme != current.floatingBarTheme
                || $0.floatingBarTintHex != current.floatingBarTintHex
                || $0.floatingBarCornerRadius != current.floatingBarCornerRadius
                || $0.floatingBarIconSize != current.floatingBarIconSize
                || $0.hideMainStatusIcon != current.hideMainStatusIcon
                || $0.activeProfileId != current.activeProfileId
                || $0.activeProfile.itemOrder != current.activeProfile.itemOrder
                || $0.activeProfile.groups != current.activeProfile.groups
        } ?? true
        if floatingBarChanged {
            onRequestSyncFloatingBarAppearance?()
        }

        let monitorChanged = prev.map {
            $0.enableHoverTrigger != current.enableHoverTrigger
                || $0.hoverTriggerDelayMs != current.hoverTriggerDelayMs
                || $0.enableScrollTrigger != current.enableScrollTrigger
                || $0.menuBarQuickHideGesture != current.menuBarQuickHideGesture
                || $0.emptyMenuBarClickMode != current.emptyMenuBarClickMode
                || $0.hideMainStatusIcon != current.hideMainStatusIcon
                || $0.triggers != current.triggers
        } ?? true
        if monitorChanged {
            let validRestoreTriggerIDs = Set(
                current.triggers
                    .filter { $0.isEnabled && $0.restorationPolicy == .restorePrevious }
                    .map(\.id)
            )
            triggerSavedStates = triggerSavedStates.filter { validRestoreTriggerIDs.contains($0.key) }
            let monitorReqs = automationMonitorRequirements
            if monitorReqs.needsWiFiSSID {
                refreshWiFiLocationAuthorizationStatus()
            }
            systemMonitor.updateInteractionSettings(
                hoverEnabled: current.enableHoverTrigger,
                hoverDelayMs: current.hoverTriggerDelayMs,
                scrollEnabled: current.enableScrollTrigger,
                quickHideGesture: current.menuBarQuickHideGesture,
                emptyMenuBarClickMode: current.emptyMenuBarClickMode,
                needsBatteryCheck: monitorReqs.needsBattery,
                needsMicCheck: monitorReqs.needsMic,
                needsScreenSharingCheck: monitorReqs.needsScreenSharing,
                needsWiFiSSIDCheck: monitorReqs.needsWiFiSSID,
                needsTimeScheduleCheck: monitorReqs.needsTimeSchedule,
                hideMainStatusIcon: current.hideMainStatusIcon
            )
        }

        let hotkeysChanged = prev.map {
            $0.commandBarHotkey != current.commandBarHotkey
                || $0.toggleHiddenHotkey != current.toggleHiddenHotkey
                || $0.toggleFloatingBarHotkey != current.toggleFloatingBarHotkey
                || $0.toggleOrganizeHotkey != current.toggleOrganizeHotkey
                || $0.toggleFocusModeHotkey != current.toggleFocusModeHotkey
                || $0.perItemHotkeys != current.perItemHotkeys
        } ?? true
        if hotkeysChanged {
            registerHotkeys()
        }

        if prev?.showHiddenItemsOnBigScreen != current.showHiddenItemsOnBigScreen
            || prev?.bigScreenMinWidth != current.bigScreenMinWidth {
            evaluateBigScreenAutoExpandIfNeeded()
        }

        let stylingChanged = prev.map {
            $0.menuBarStyling != current.menuBarStyling
                || $0.hideMainStatusIcon != current.hideMainStatusIcon
                || $0.spacers != current.spacers
        } ?? true
        if stylingChanged {
            updateMenuBarStylingOverlay(boundaries: separatorEngine.currentBoundaries())
        }

        return true
    }

    private func syncLiveRightOfToggleSectionsToActiveProfile() {
        guard let idx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }),
              let mainMinX = separatorEngine.currentBoundaries().mainToggleMinX,
              mainMinX >= ScreenMenuBarBounds.minQuartzX() + 40 else {
            return
        }
        // Only promote items physically sitting to the right of `•••` (mainToggle) to `.alwaysShown`,
        // preserving `.hidden` / `.alwaysHidden` rules to the left of `•••` or offscreen even if expanded inline.
        for item in items where !item.isSystemItem {
            if !item.isOffscreen && item.bounds.midX >= mainMinX - 2.0 {
                settings.profiles[idx].itemSections[item.key.canonicalID] = .alwaysShown
            }
        }
    }

    func setUseNativeMacOS27Hiding(_ enabled: Bool) {
        let target: MacOS27HidingEngine = enabled
            ? (hasControlCenterPlistAccess ? .controlCenterNative : .assessmentMode)
            : .classicSpacer
        setHidingEngine(target, promptIfNeeded: false)
    }

    func setHidingEngine(
        _ engine: MacOS27HidingEngine,
        promptIfNeeded: Bool = true,
        attachedTo window: NSWindow? = nil
    ) {
        DiagnosticRecorder.shared.record(
            .hiding,
            "Switching hiding engine",
            metadata: [
                "from": settings.hidingEngine.rawValue,
                "to": engine.rawValue,
                "hasControlCenterPlistAccess": "\(hasControlCenterPlistAccess)"
            ]
        )
        invalidateCatalogScanDetectors()
        crowdingDebouncer.resetPending()
        if engine != .classicSpacer {
            syncLiveRightOfToggleSectionsToActiveProfile()
        } else {
            automaticOverflowBundleIDs.removeAll()
            isOverflowCollapsed = false
        }

        if engine != .controlCenterNative {
            controlCenterVisibilityService.restoreAllAndDeactivate(
                menuBarPrefs: systemMenuBarPrefs
            )
        }
        if engine != .assessmentMode {
            nativeHidingService.deactivateAll()
        }

        catalogService.recordHidingLayoutTransition(cooldownSeconds: 0.92)
        settings.hasMigratedToNativeMacOS27Default = true
        settings.hidingEngine = engine
        settings.useNativeMacOS27Hiding = (engine != .classicSpacer)
        saveSettings()

        if engine == .controlCenterNative && !hasControlCenterPlistAccess && promptIfNeeded {
            requestControlCenterPlistAccess(attachedTo: window, switchEngineOnGrant: true)
            return
        }

        separatorEngine.applyMode(displayMode)
        schedulePostTransitionSnapshotRefresh(delayMs: 950)
    }

    private func activeRecentlyLaunchedBundles(now: Date = Date()) -> Set<String> {
        recentlyLaunchedBundleIDs = recentlyLaunchedBundleIDs.filter { now.timeIntervalSince($0.value) < 20.0 }
        return Set(recentlyLaunchedBundleIDs.keys.filter { bid in
            let saved = savedSectionPreference(forBundleID: bid)
            return saved == nil || saved == .alwaysShown
        })
    }

    private func grantConcealmentTransitionGrace(forBundles bundles: Set<String>, duration: TimeInterval = 1.6) {
        let now = Date()
        concealmentTransitionGraceUntilByBundleLower = concealmentTransitionGraceUntilByBundleLower.filter { $0.value > now }
        let deadline = now.addingTimeInterval(duration)
        let runningBids = RunningAppCache.shared.bundleIDs
        let savedBids = settings.activeProfile.itemSections.keys
            .map { MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: $0) }
            .filter { !$0.isEmpty }
        for bid in bundles where !bid.isEmpty {
            concealmentTransitionGraceUntilByBundleLower[bid.lowercased()] = deadline
            for runningBid in runningBids where BundleIdentityMatcher.isDirectCompanionHelper(bid, runningBid) {
                concealmentTransitionGraceUntilByBundleLower[runningBid.lowercased()] = deadline
            }
            for savedBid in savedBids where BundleIdentityMatcher.isDirectCompanionHelper(bid, savedBid) {
                concealmentTransitionGraceUntilByBundleLower[savedBid.lowercased()] = deadline
            }
        }
    }

    private func isInConcealmentTransitionGrace(bundleID: String, now: Date = Date()) -> Bool {
        let bidLower = bundleID.lowercased()
        guard !bidLower.isEmpty else { return false }
        if let exact = concealmentTransitionGraceUntilByBundleLower[bidLower], now < exact {
            return true
        }
        for (key, deadline) in concealmentTransitionGraceUntilByBundleLower where now < deadline {
            if BundleIdentityMatcher.isDirectCompanionHelper(key, bidLower) {
                return true
            }
        }
        return false
    }

    private func grantLaunchGlyphCaptureGrace(forBundleID bundleID: String, duration: TimeInterval = 3.5) {
        guard effectiveHidingEngine != .classicSpacer,
              settings.enableScreenCaptureSnapshots,
              isScreenRecordingGranted,
              !bundleID.isEmpty,
              !bundleID.hasPrefix("com.apple."),
              !catalogService.hasFreshCachedGlyph(forBundleID: bundleID) else {
            return
        }
        let deadline = Date().addingTimeInterval(duration)
        pendingLaunchGlyphCaptureUntilByBundleLower[bundleID.lowercased()] = deadline
        for runningBid in RunningAppCache.shared.bundleIDs where BundleIdentityMatcher.isDirectCompanionHelper(bundleID, runningBid) {
            pendingLaunchGlyphCaptureUntilByBundleLower[runningBid.lowercased()] = deadline
        }
        for savedKey in settings.activeProfile.itemSections.keys {
            let savedBid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: savedKey)
            if !savedBid.isEmpty && BundleIdentityMatcher.isDirectCompanionHelper(bundleID, savedBid) {
                pendingLaunchGlyphCaptureUntilByBundleLower[savedBid.lowercased()] = deadline
            }
        }
        for savedBidLower in persistedTopologyByBundleLower.keys where BundleIdentityMatcher.isDirectCompanionHelper(bundleID, savedBidLower) {
            pendingLaunchGlyphCaptureUntilByBundleLower[savedBidLower] = deadline
        }
    }

    private func clearLaunchGlyphCaptureGrace(forBundleID bundleID: String) {
        guard !bundleID.isEmpty else { return }
        let targetLower = bundleID.lowercased()
        pendingLaunchGlyphCaptureUntilByBundleLower = pendingLaunchGlyphCaptureUntilByBundleLower.filter { key, _ in
            !(key == targetLower || BundleIdentityMatcher.isDirectCompanionHelper(key, targetLower))
        }
    }

    private func activeLaunchGlyphCaptureBundles(now: Date = Date()) -> Set<String> {
        pendingLaunchGlyphCaptureUntilByBundleLower = pendingLaunchGlyphCaptureUntilByBundleLower.filter { $0.value > now }
        guard !pendingLaunchGlyphCaptureUntilByBundleLower.isEmpty else { return [] }
        let activeLowers = Set(pendingLaunchGlyphCaptureUntilByBundleLower.keys)
        var result = Set<String>()
        for runningBid in RunningAppCache.shared.bundleIDs {
            let lower = runningBid.lowercased()
            if activeLowers.contains(lower) || activeLowers.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper($0, lower) }) {
                result.insert(runningBid)
            }
        }
        for lower in activeLowers where !result.contains(where: { $0.lowercased() == lower }) {
            result.insert(lower)
        }
        return result
    }

    private func computeFallbackIdleScanSignature() -> String {
        let pids = RunningAppCache.shared.entriesByPID.keys.sorted().map(String.init).joined(separator: ",")
        let concealed = controlCenterVisibilityService.activeConcealedBundleIDs.sorted().joined(separator: ",")
        let screenSig = NSScreen.screens.map { screen in
            let f = screen.frame
            return "\(Int(f.origin.x)),\(Int(f.origin.y)),\(Int(f.width))x\(Int(f.height))"
        }.joined(separator: ";")
        return "\(String(describing: displayMode))|\(settings.activeProfile.id.uuidString)|\(nativeHidingConcealedCount)|\(concealed)|\(screenSig)|\(pids)"
    }

    func effectiveLeftBarrierAndScreenMaxX(
        on targetScreen: NSScreen? = nil,
        referenceRightX: Double? = nil
    ) -> (leftBarrierX: Double?, screenMaxX: Double?) {
        let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first
        let screenMinX = screen.map { Double($0.frame.minX) } ?? 0.0
        let screenMaxX = screen.map { Double($0.frame.maxX) }
        let notchRight = screen?.auxiliaryTopRightArea.map { Double($0.minX) }
        let appMenuRight = catalogService.frontmostAppMenuRightEdge(on: screen).map(Double.init)

        let resolvedReferenceRightX: Double?
        if let referenceRightX {
            resolvedReferenceRightX = referenceRightX
        } else {
            var candidates: [Double] = items
                .filter {
                    !$0.isOffscreen
                        && $0.bounds.width > 1.5
                        && ScreenMenuBarBounds.isOnscreen($0.bounds)
                        && (screen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === screen)
                }
                .map(\.bounds.x)
            for ownFrame in separatorEngine.liveVisibleStatusItemFramesInCG() {
                if screen == nil || ScreenMenuBarBounds.quartzScreen(for: ownFrame) === screen {
                    candidates.append(Double(ownFrame.minX))
                }
            }
            resolvedReferenceRightX = candidates.min() ?? screenMaxX
        }

        let pillsOnScreen = catalogService.lastLiveActivityFrames.filter { frame in
            guard let screen else { return true }
            return ScreenMenuBarBounds.quartzScreen(for: frame) === screen
        }
        let barrier = NativeOverflowPlanner.computeEffectiveLeftBarrierX(
            screenMinX: screenMinX,
            screenMaxX: screenMaxX,
            notchRightX: notchRight,
            frontmostAppMenuRightX: appMenuRight,
            liveActivityFramesOnScreen: pillsOnScreen,
            referenceRightX: resolvedReferenceRightX
        )
        return (barrier, screenMaxX)
    }

    private func runningAppPathsByBundleLowercase() -> [String: String] {
        RunningAppCache.shared.appPathsByBundleLower
    }

    func recomputeAutomaticOverflowIfNeeded(expectedIncomingWidth: Double = 0, forceImmediateCommit: Bool = false) {
        guard effectiveHidingEngine != .classicSpacer,
              settings.enableOverflowProtection,
              displayMode != .allExpandedForOrganizing else {
            if !automaticOverflowBundleIDs.isEmpty {
                automaticOverflowBundleIDs.removeAll()
                isOverflowCollapsed = false
            }
            return
        }
        guard !isReordering,
              !hasActiveTemporaryActivationSession,
              !isBootstrappingHiddenGlyphs else {
            return
        }
        // macOS 27.3+: while a Live Activity pill (e.g. AXVisualSupportAgent) is expanded or animating,
        // freeze automatic overflow so transient pill geometry never hides alwaysShown apps.
        if catalogService.lastLiveActivityIsExpanded || catalogService.isLiveActivityTransitioning {
            crowdingDebouncer.recordExternalTransition()
            return
        }

        var protectedSet = NativeHidingPlanner.protectedBundleIDs
            .union(activeRecentlyLaunchedBundles())
            .union(nativeHidingService.activeTemporaryRevealBundles)
            .union(controlCenterVisibilityService.activeTemporaryRevealBundles)
        if let own = Bundle.main.bundleIdentifier, !own.isEmpty {
            protectedSet.insert(own)
        }

        let activeScreen = NSScreen.main ?? NSScreen.screens.first
        var visibleItems = items.filter {
            !$0.isOffscreen
                && ScreenMenuBarBounds.isOnscreen($0.bounds)
                && (activeScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === activeScreen)
                && !nativeHidingService.isBundleConcealed($0.bundleIdentifier)
                && !controlCenterVisibilityService.isBundleConcealed($0.bundleIdentifier)
        }
        let ownBid = Bundle.main.bundleIdentifier ?? "com.douhuabar.app"
        let mainToggleVisible = separatorEngine.isMainToggleVisiblyOnscreen()
        if !settings.hideMainStatusIcon,
           mainToggleVisible,
           let mainFrame = separatorEngine.liveVisibleStatusItemFramesInCG().first(where: {
               activeScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0) === activeScreen
           }) {
            visibleItems.append(
                MenuBarItemSnapshot(
                    key: MenuBarItemKey(bundleIdentifier: ownBid, itemTitle: "DouhuaBar.MainToggle"),
                    displayName: "Douhua Bar",
                    ownerName: "Douhua Bar",
                    bundleIdentifier: ownBid,
                    pid: ProcessInfo.processInfo.processIdentifier,
                    windowID: 0,
                    bounds: CodableRect(mainFrame),
                    section: .alwaysShown,
                    isMovable: false,
                    isSystemItem: true,
                    isOffscreen: false
                )
            )
        }
        let effectiveIncomingWidth = (!settings.hideMainStatusIcon && !mainToggleVisible)
            ? max(expectedIncomingWidth, 44.0)
            : expectedIncomingWidth
        let geometry = effectiveLeftBarrierAndScreenMaxX(
            on: activeScreen,
            referenceRightX: visibleItems.filter { !$0.isOffscreen && $0.bounds.width > 1.5 }.map(\.bounds.x).min()
        )

        let updatedOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: visibleItems,
            allItems: items,
            sawSystemOverflowIndicator: catalogService.lastScanSawOverflowIndicator,
            leftBarrierX: geometry.leftBarrierX,
            screenMaxX: geometry.screenMaxX,
            existingOverflowBundles: automaticOverflowBundleIDs,
            protectedBundleIDs: protectedSet,
            expectedIncomingItemWidth: effectiveIncomingWidth,
            preferConcealingShownBeforeHidden: (displayMode == .hiddenExpandedInline && settings.hideShownItemsWhenRevealingHidden)
        )
        if forceImmediateCommit {
            crowdingDebouncer.resetPending()
            automaticOverflowBundleIDs = updatedOverflow
            isOverflowCollapsed = !updatedOverflow.isEmpty
        } else if let settledOverflow = crowdingDebouncer.evaluate(
            proposedBundles: updatedOverflow,
            currentBundles: automaticOverflowBundleIDs,
            now: Date()
        ) {
            automaticOverflowBundleIDs = settledOverflow
            isOverflowCollapsed = !settledOverflow.isEmpty
        } else {
            isOverflowCollapsed = !automaticOverflowBundleIDs.isEmpty
        }
    }

    private func concealedOrManagedHiddenBundleIDs() -> Set<String> {
        var result = Set<String>()
        func insertIfThirdParty(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("com.apple.") else { return }
            result.insert(trimmed)
        }
        for item in items where !item.isSystemItem && item.section != .alwaysShown {
            insertIfThirdParty(item.bundleIdentifier)
        }
        for profile in settings.profiles {
            for (key, sec) in profile.itemSections where sec != .alwaysShown {
                insertIfThirdParty(MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key))
            }
        }
        for bid in automaticOverflowBundleIDs { insertIfThirdParty(bid) }
        for bid in activationTempConcealBundleIDs { insertIfThirdParty(bid) }
        for bid in controlCenterVisibilityService.activeConcealedBundleIDs { insertIfThirdParty(bid) }
        return result
    }

    private func knownThirdPartyMenuBarBundleIDs(
        excluding excludedBundles: Set<String> = [],
        includeHistoricalClickCounts: Bool = false
    ) -> Set<String> {
        let excludedLower = Set(excludedBundles.map { $0.lowercased() })
        var result = Set<String>()
        func addIfValid(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let lower = trimmed.lowercased()
            guard !lower.hasPrefix("com.apple."),
                  !excludedLower.contains(lower) else { return }
            result.insert(trimmed)
        }
        for item in items where !item.isSystemItem {
            addIfValid(item.bundleIdentifier)
        }
        for key in settings.activeProfile.itemSections.keys {
            addIfValid(MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key))
        }
        if includeHistoricalClickCounts {
            for key in runtimeItemClickCounts.keys {
                addIfValid(MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key))
            }
        }
        return result
    }

    func syncNativeHidingIfNeeded() {
        isNativeHidingAvailable = NativeAssessmentHidingService.isAvailable
        let targetEngine = settings.hidingEngine

        guard targetEngine != .classicSpacer,
              displayMode != .allExpandedForOrganizing else {
            let wasDividerUsingNative = separatorEngine.isNativeHidingActive
            if nativeHidingService.isAssertionActive {
                nativeHidingService.deactivateAll()
            }
            if targetEngine == .classicSpacer {
                controlCenterVisibilityService.restoreAllAndDeactivate(
                    menuBarPrefs: systemMenuBarPrefs
                )
            } else if controlCenterVisibilityService.hasControlCenterPlistAccess {
                let allKnown = knownThirdPartyMenuBarBundleIDs()
                if controlCenterVisibilityService.isActive
                    || !controlCenterVisibilityService.activeConcealedBundleIDs.isEmpty
                    || !allKnown.isEmpty {
                    let prevConcealed = controlCenterVisibilityService.activeConcealedBundleIDs
                    controlCenterVisibilityService.reconcile(
                        desiredHiddenBundles: [],
                        protectedBundles: NativeHidingPlanner.protectedBundleIDs,
                        runningAppPathsByBundleLower: RunningAppCache.shared.appPathsByBundleLower,
                        runningAppExecutablePathsByBundleLower: RunningAppCache.shared.executablePathsByBundleLower,
                        alwaysShownBundles: allKnown,
                        menuBarPrefs: systemMenuBarPrefs
                    )
                    if controlCenterVisibilityService.activeConcealedBundleIDs != prevConcealed {
                        catalogService.invalidateCaptureGeneration()
                    }
                }
            }
            separatorEngine.isNativeHidingActive = false
            isNativeHidingCurrentlyActive = false
            nativeHidingConcealedCount = 0
            isControlCenterHidingActive = controlCenterVisibilityService.isActive
            controlCenterConcealedCount = controlCenterVisibilityService.activeConcealedBundleIDs.count
            controlCenterUnmatchedBundles = controlCenterVisibilityService.unmatchedHiddenBundleIDs.sorted()
            controlCenterLastError = controlCenterVisibilityService.lastErrorDescription
            syncFocusMirrorVisibility()
            if wasDividerUsingNative {
                separatorEngine.applyMode(displayMode)
            }
            return
        }

        let runningBids = RunningAppCache.shared.bundleIDs
        let concealShown = isFocusModeActive && (displayMode == .collapsed)
        let concealHidden = (displayMode == .collapsed)
        let concealAlwaysHidden = (displayMode == .collapsed || displayMode == .hiddenExpandedInline)
        let extraAllowed = concealShown ? Set<String>() : activeRecentlyLaunchedBundles().union(activeLaunchGlyphCaptureBundles())

        let combinedTempRevealBundles = nativeHidingService.activeTemporaryRevealBundles
            .union(controlCenterVisibilityService.activeTemporaryRevealBundles)
        var combinedExtraConcealed = automaticOverflowBundleIDs.union(activationTempConcealBundleIDs)
        if displayMode == .hiddenExpandedInline && settings.hideShownItemsWhenRevealingHidden {
            let ownBid = Bundle.main.bundleIdentifier
            var shownThirdParty = Set<String>()
            var hiddenThirdParty = Set<String>()
            for item in items where !item.isSystemItem && !item.bundleIdentifier.isEmpty {
                let bid = item.bundleIdentifier
                guard bid != ownBid,
                      !NativeHidingPlanner.protectedBundleIDs.contains(bid) else { continue }
                if item.section == .alwaysShown {
                    if !combinedTempRevealBundles.contains(bid) && !extraAllowed.contains(bid) {
                        shownThirdParty.insert(bid)
                    }
                } else if item.section == .hidden {
                    hiddenThirdParty.insert(bid)
                }
            }
            if !hiddenThirdParty.isEmpty
                && (shownThirdParty.count + hiddenThirdParty.count >= 7 || catalogService.lastScanSawOverflowIndicator) {
                combinedExtraConcealed.formUnion(shownThirdParty)
            }
        }

        let plan = NativeHidingPlanner.computePlan(
            ownBundleID: Bundle.main.bundleIdentifier,
            runningBundleIDs: runningBids,
            items: items,
            savedSections: settings.activeProfile.itemSections,
            concealHidden: concealHidden,
            concealAlwaysHidden: concealAlwaysHidden,
            temporaryRevealBundleIDs: combinedTempRevealBundles,
            extraAllowedBundleIDs: extraAllowed,
            extraConcealedBundleIDs: combinedExtraConcealed,
            concealShown: concealShown
        )

        let prevNativeActive = separatorEngine.isNativeHidingActive

        if targetEngine == .controlCenterNative {
            hasControlCenterPlistAccess = controlCenterVisibilityService.hasControlCenterPlistAccess

            var ccHealthy = false
            if hasControlCenterPlistAccess {
                let concealedLower = Set(plan.concealedBundleIDs.map { $0.lowercased() })
                let alwaysShownBundles: Set<String>
                if concealShown {
                    alwaysShownBundles = []
                } else {
                    var allowed = knownThirdPartyMenuBarBundleIDs(excluding: concealedLower)
                    for item in items where item.section == .alwaysShown && !item.bundleIdentifier.isEmpty {
                        if !concealedLower.contains(item.bundleIdentifier.lowercased()) {
                            allowed.insert(item.bundleIdentifier)
                        }
                    }
                    for (key, sec) in settings.activeProfile.itemSections where sec == .alwaysShown {
                        let bid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
                        if !bid.isEmpty && !concealedLower.contains(bid.lowercased()) {
                            allowed.insert(bid)
                        }
                    }
                    if displayMode == .hiddenExpandedInline {
                        for item in items where item.section == .hidden && !item.bundleIdentifier.isEmpty {
                            if !concealedLower.contains(item.bundleIdentifier.lowercased()) {
                                allowed.insert(item.bundleIdentifier)
                            }
                        }
                        for (key, sec) in settings.activeProfile.itemSections where sec == .hidden {
                            let bid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
                            if !bid.isEmpty && !concealedLower.contains(bid.lowercased()) {
                                allowed.insert(bid)
                            }
                        }
                    }
                    alwaysShownBundles = allowed
                }
                var protected = NativeHidingPlanner.protectedBundleIDs
                if let ownBid = Bundle.main.bundleIdentifier, !ownBid.isEmpty {
                    protected.insert(ownBid)
                }
                protected.formUnion(items.filter(\.isSystemItem).map(\.bundleIdentifier))

                let prevConcealed = controlCenterVisibilityService.activeConcealedBundleIDs
                controlCenterVisibilityService.reconcile(
                    desiredHiddenBundles: plan.concealedBundleIDs,
                    protectedBundles: protected,
                    runningAppPathsByBundleLower: RunningAppCache.shared.appPathsByBundleLower,
                    runningAppExecutablePathsByBundleLower: RunningAppCache.shared.executablePathsByBundleLower,
                    alwaysShownBundles: alwaysShownBundles,
                    extraTemporaryRevealBundles: concealShown ? [] : activeLaunchGlyphCaptureBundles(),
                    menuBarPrefs: systemMenuBarPrefs
                )
                if controlCenterVisibilityService.activeConcealedBundleIDs != prevConcealed {
                    catalogService.recordHidingLayoutTransition(cooldownSeconds: 0.92)
                    schedulePostTransitionSnapshotRefresh(delayMs: 950)
                }

                // In Control Center Native Mode, stay healthy as long as plist access works;
                // per-app unmatched bundles are handled cleanly by `isUsingClassicFallback(forBundleID:)`.
                ccHealthy = (controlCenterVisibilityService.lastErrorDescription == nil)
            }

            isControlCenterHidingActive = controlCenterVisibilityService.isActive
            controlCenterConcealedCount = controlCenterVisibilityService.activeConcealedBundleIDs.count
            controlCenterUnmatchedBundles = controlCenterVisibilityService.unmatchedHiddenBundleIDs.sorted()
            controlCenterLastError = controlCenterVisibilityService.lastErrorDescription

            if ccHealthy {
                if nativeHidingService.isAssertionActive {
                    nativeHidingService.deactivateAll()
                }
                separatorEngine.isNativeHidingActive = true
                isNativeHidingCurrentlyActive = false
                nativeHidingConcealedCount = 0
                nativeHidingLastError = nil
                syncFocusMirrorVisibility()
                if !prevNativeActive {
                    separatorEngine.applyMode(displayMode)
                }
                return
            }

            if NativeAssessmentHidingService.isAvailable {
                let shouldDividerUseNative = (nativeHidingService.lastErrorDescription == nil)
                separatorEngine.isNativeHidingActive = shouldDividerUseNative
                probeFocusBeforeActivatingAssertionIfNeeded(plan: plan)
                let prevAssessmentConcealed = nativeHidingService.activeConcealedBundleIDs
                nativeHidingService.reconcile(plan: plan)
                if nativeHidingService.activeConcealedBundleIDs != prevAssessmentConcealed {
                    catalogService.recordHidingLayoutTransition(cooldownSeconds: 0.92)
                    schedulePostTransitionSnapshotRefresh(delayMs: 950)
                }
                isNativeHidingCurrentlyActive = nativeHidingService.isAssertionActive
                nativeHidingConcealedCount = nativeHidingService.activeConcealedBundleIDs.count
                nativeHidingLastError = nativeHidingService.lastErrorDescription
                syncFocusMirrorVisibility()
                let needsFallbackCollapse = !shouldDividerUseNative
                    && displayMode == .collapsed
                    && !separatorEngine.isPhysicallyCollapsed
                    && !isReordering
                    && !isTemporarilyActivatingItem
                    && !isBootstrappingHiddenGlyphs
                if prevNativeActive != shouldDividerUseNative || needsFallbackCollapse {
                    separatorEngine.applyMode(displayMode)
                }
                return
            }

            separatorEngine.isNativeHidingActive = false
            isNativeHidingCurrentlyActive = false
            nativeHidingConcealedCount = 0
            syncFocusMirrorVisibility()
            let needsClassicCollapse = displayMode == .collapsed
                && !separatorEngine.isPhysicallyCollapsed
                && !isReordering
                && !isTemporarilyActivatingItem
                && !isBootstrappingHiddenGlyphs
            if prevNativeActive || needsClassicCollapse {
                separatorEngine.applyMode(displayMode)
            }
            return
        }

        // `.assessmentMode` (direct)
        if controlCenterVisibilityService.isActive || !controlCenterVisibilityService.activeConcealedBundleIDs.isEmpty {
            controlCenterVisibilityService.restoreAllAndDeactivate(
                menuBarPrefs: systemMenuBarPrefs
            )
        }
        controlCenterLastError = nil
        controlCenterUnmatchedBundles = []
        isControlCenterHidingActive = controlCenterVisibilityService.isActive
        controlCenterConcealedCount = controlCenterVisibilityService.activeConcealedBundleIDs.count

        let shouldDividerUseNative = NativeAssessmentHidingService.isAvailable
            && (nativeHidingService.lastErrorDescription == nil)
        separatorEngine.isNativeHidingActive = shouldDividerUseNative
        probeFocusBeforeActivatingAssertionIfNeeded(plan: plan)
        let prevAssessmentConcealed = nativeHidingService.activeConcealedBundleIDs
        nativeHidingService.reconcile(plan: plan)
        if nativeHidingService.activeConcealedBundleIDs != prevAssessmentConcealed {
            catalogService.recordHidingLayoutTransition(cooldownSeconds: 0.92)
            schedulePostTransitionSnapshotRefresh(delayMs: 950)
        }

        isNativeHidingCurrentlyActive = nativeHidingService.isAssertionActive
        nativeHidingConcealedCount = nativeHidingService.activeConcealedBundleIDs.count
        nativeHidingLastError = nativeHidingService.lastErrorDescription
        syncFocusMirrorVisibility()

        let needsFallbackCollapse = !shouldDividerUseNative
            && displayMode == .collapsed
            && !separatorEngine.isPhysicallyCollapsed
            && !isReordering
            && !isTemporarilyActivatingItem
            && !isBootstrappingHiddenGlyphs
        if prevNativeActive != shouldDividerUseNative || needsFallbackCollapse {
            separatorEngine.applyMode(displayMode)
        }
    }

    private func allConcealableThirdPartyBundles(excludingTargetBundleID targetBundleID: String) -> Set<String> {
        let ownBid = Bundle.main.bundleIdentifier
        var conceal = Set<String>()
        for item in items where !item.isSystemItem && !item.bundleIdentifier.isEmpty {
            conceal.insert(item.bundleIdentifier)
        }
        for bid in RunningAppCache.shared.bundleIDs where !bid.isEmpty && !bid.hasPrefix("com.apple.") {
            conceal.insert(bid)
        }
        let protectedLower = Set(NativeHidingPlanner.protectedBundleIDs.map { $0.lowercased() })
        conceal = conceal.filter { !protectedLower.contains($0.lowercased()) }
        if let ownBid, !ownBid.isEmpty {
            conceal = conceal.filter { $0.caseInsensitiveCompare(ownBid) != .orderedSame }
        }
        conceal = conceal.filter { bid in
            bid.caseInsensitiveCompare(targetBundleID) != .orderedSame
                && !BundleIdentityMatcher.isDirectCompanionHelper(bid, targetBundleID)
        }
        return conceal
    }

    private func beginSoloPeekReveal(for item: MenuBarItemSnapshot) -> Bool {
        guard NativeAssessmentHidingService.isAvailable else { return false }
        let conceal = allConcealableThirdPartyBundles(excludingTargetBundleID: item.bundleIdentifier)
        guard !conceal.isEmpty else { return false }

        var allowed = RunningAppCache.shared.bundleIDs
            .union(items.map(\.bundleIdentifier).filter { !$0.isEmpty })
            .union(NativeHidingPlanner.protectedBundleIDs)
        allowed.insert(item.bundleIdentifier)
        if let ownBid = Bundle.main.bundleIdentifier, !ownBid.isEmpty {
            allowed.insert(ownBid)
        }
        let concealLower = Set(conceal.map { $0.lowercased() })
        allowed = allowed.filter { !concealLower.contains($0.lowercased()) }

        activeActivationUsedSoloPeek = true
        nativeHidingService.setPeekOverride(allowedBundleIDs: allowed, concealedBundleIDs: conceal)
        return true
    }

    func refreshSnapshots() {
        snapshots = store.listSnapshots()
    }

    func saveManualSnapshot() {
        _ = try? store.saveRollingSnapshot(settingsSnapshotForPersistence())
        refreshSnapshots()
        statusBannerMessage = "✓ \(l10n.createSnapshotBtn)"
    }

    func restoreSnapshot(_ snapshot: ConfigSnapshotMeta) {
        do {
            let loaded = try store.importSettings(from: snapshot.url)
            _ = try? store.saveRollingSnapshot(settingsSnapshotForPersistence())
            refreshSnapshots()
            triggerSavedStates.removeAll()
            self.settings = loaded
            migrateLegacyVolatileKeysIfNeeded()
            self.runtimeItemClickCounts = self.settings.itemClickCounts
            let saved = saveSettings()
            DiagnosticRecorder.shared.setEnabled(self.settings.diagnosticCaptureEnabled)
            refreshDiagnosticCaptureStatus()
            if saved {
                statusBannerMessage = "✓ \(l10n.restoreSnapshotBtn): \(snapshot.filename)"
            }
            Task { await applyProfileLayoutRulesIfPossible() }
        } catch {
            statusBannerMessage = "⚠ \(error.localizedDescription)"
        }
    }

    func importExternalOrganizerPlist(at url: URL) {
        do {
            let snapshotSettings = settingsSnapshotForPersistence()
            let imported = try store.importFromExternalOrganizerPlist(at: url, into: snapshotSettings)
            _ = try? store.saveRollingSnapshot(snapshotSettings)
            refreshSnapshots()
            triggerSavedStates.removeAll()
            self.settings = imported
            migrateLegacyVolatileKeysIfNeeded()
            self.runtimeItemClickCounts = self.settings.itemClickCounts
            let saved = saveSettings()
            if saved {
                statusBannerMessage = "✓ \(url.lastPathComponent)"
            }
            Task { await applyProfileLayoutRulesIfPossible() }
        } catch {
            statusBannerMessage = "⚠ \(error.localizedDescription)"
        }
    }

    func addGroupToActiveProfile(name: String, iconName: String = "folder.fill") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else { return }
        settings.profiles[idx].groups.append(BarItemGroup(name: trimmed, iconName: iconName))
        saveSettings()
    }

    func deleteGroupFromActiveProfile(id: UUID) {
        guard let idx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }) else { return }
        settings.profiles[idx].groups.removeAll { $0.id == id }
        saveSettings()
    }

    func toggleItemInGroup(canonicalID: String, groupID: UUID) {
        guard let pIdx = settings.profiles.firstIndex(where: { $0.id == settings.activeProfileId }),
              let gIdx = settings.profiles[pIdx].groups.firstIndex(where: { $0.id == groupID }) else { return }
        if settings.profiles[pIdx].groups[gIdx].canonicalIDs.contains(canonicalID) {
            settings.profiles[pIdx].groups[gIdx].canonicalIDs.removeAll { $0 == canonicalID }
        } else {
            settings.profiles[pIdx].groups[gIdx].canonicalIDs.append(canonicalID)
        }
        saveSettings()
    }

    func refreshSubMenuIndex(force: Bool = false) async {
        let targets: [AXSubMenuIndexTarget] = items.compactMap { item in
            guard let ax = catalogService.axElementsBySnapshotID[item.id] else { return nil }
            return AXSubMenuIndexTarget(item: item, box: AXElementBox(element: ax))
        }
        let nodes = await subMenuIndexer.refreshIfStale(
            targets: targets,
            force: force
        )
        self.subMenuNodes = nodes
    }

    func executeSubMenuNode(_ node: SubMenuActionNode) {
        Task {
            let ok = await subMenuIndexer.performAction(nodeID: node.id)
            if !ok, let parent = items.first(where: { $0.key.canonicalID == node.itemCanonicalID }) {
                _ = await activateItemWaitingForClick(parent)
                try? await Task.sleep(for: .milliseconds(240))
                await refreshSubMenuIndex(force: true)
                _ = await subMenuIndexer.performAction(nodeID: node.id)
            }
        }
    }

    func refreshHygieneMetrics() {
        hygieneMetrics = hygieneService.collectMetrics(from: items, clickCounts: runtimeItemClickCounts)
    }

    func confirmAndQuitMenuBarApp(pid: Int32, bundleIdentifier: String? = nil, appName: String? = nil) {
        let resolvedBundleID = bundleIdentifier
            ?? items.first(where: { $0.pid == pid })?.bundleIdentifier
            ?? RunningAppCache.shared.entry(forPID: pid)?.bundleIdentifier
            ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        let resolvedName = appName
            ?? items.first(where: { $0.pid == pid })?.ownerName
            ?? RunningAppCache.shared.entry(forPID: pid)?.localizedName
            ?? "PID \(pid)"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l10n.confirmQuitAppTitle
        alert.informativeText = l10n.confirmQuitAppMessage(resolvedName)
        alert.addButton(withTitle: l10n.confirmActionBtn)
        alert.addButton(withTitle: l10n.cancelBtn)
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            quitMenuBarApp(pid: pid, bundleIdentifier: resolvedBundleID)
        }
    }

    func quitMenuBarApp(pid: Int32, bundleIdentifier: String? = nil) {
        let resolvedBundleID = bundleIdentifier
            ?? items.first(where: { $0.pid == pid })?.bundleIdentifier
            ?? RunningAppCache.shared.entry(forPID: pid)?.bundleIdentifier
            ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        if hygieneService.terminateApp(pid: pid, bundleIdentifier: resolvedBundleID) {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                await refreshCatalog(captureSnapshots: false)
                refreshHygieneMetrics()
            }
        }
    }

    func toggleTopping(_ topping: ToppingIdentifier, enabled: Bool) {
        if enabled {
            settings.enabledToppings.insert(topping)
        } else {
            settings.enabledToppings.remove(topping)
        }
        saveSettings()
    }

    func registerHotkeys() {
        hotkeyManager.updateShortcuts(
            commandBar: settings.commandBarHotkey,
            toggleHidden: settings.toggleHiddenHotkey,
            toggleFloatingBar: settings.toggleFloatingBarHotkey,
            toggleOrganize: settings.toggleOrganizeHotkey,
            toggleFocusMode: settings.toggleFocusModeHotkey,
            onCommandBar: { [weak self] in
                self?.onRequestToggleCommandBar?()
            },
            onToggleHidden: { [weak self] in
                self?.toggleInlineHiddenSection()
            },
            onToggleFloatingBar: { [weak self] in
                self?.toggleFloatingBar()
            },
            onToggleOrganize: { [weak self] in
                self?.toggleOrganizeMode()
            },
            onToggleFocusMode: { [weak self] in
                self?.toggleFocusMode()
            }
        )
        hotkeyManager.updateItemHotkeys(settings.perItemHotkeys) { [weak self] canonicalID in
            self?.triggerItemByCanonicalID(canonicalID)
        }
        failedHotkeySlots = hotkeyManager.failedSlots
        failedItemHotkeyIDs = hotkeyManager.failedItemCanonicalIDs
        if !failedHotkeySlots.isEmpty || !failedItemHotkeyIDs.isEmpty {
            statusBannerMessage = l10n.hotkeyRegisterFailed
        }
    }

    func triggerItemByCanonicalID(_ canonicalID: String) {
        if let target = items.first(where: { $0.key.canonicalID == canonicalID }) {
            activateItem(target, clickKind: .left)
        }
    }

    private func scheduleSaveCrowdingLaneLedger() {
        crowdingLaneLedgerSaveTask?.cancel()
        let snapshot = crowdingLaneLedger
        let key = crowdingLaneLedgerDefaultsKey
        crowdingLaneLedgerSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            if let encoded = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(encoded, forKey: key)
            }
        }
    }

    private func inlineExpansionHeadroom(on screen: NSScreen?) -> (hiddenCount: Int, available: Double, needed: Double) {
        let hiddenIDs = items.filter { $0.section == .hidden }.map(\.key.canonicalID)
        guard !hiddenIDs.isEmpty else {
            return (0, .greatestFiniteMagnitude, 0.0)
        }
        let needed = crowdingLaneLedger.estimatedTotalWidth(
            for: hiddenIDs,
            displayKey: currentDisplayWidthLedgerKey(for: screen),
            spacing: currentEffectiveItemSpacingEstimate()
        )
        let resolvedScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenMinX = Double(resolvedScreen?.frame.minX ?? 0.0)
        let screenMaxX = Double(resolvedScreen?.frame.maxX ?? 1440.0)
        var rightEdgeCandidates: [Double] = items
            .filter {
                !$0.isOffscreen
                    && ScreenMenuBarBounds.isOnscreen($0.bounds)
                    && (resolvedScreen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === resolvedScreen)
            }
            .map(\.bounds.x)
        for ownFrame in separatorEngine.liveVisibleStatusItemFramesInCG() {
            if resolvedScreen == nil || ScreenMenuBarBounds.quartzScreen(for: ownFrame) === resolvedScreen {
                rightEdgeCandidates.append(Double(ownFrame.minX))
            }
        }
        let visibleLeftmostX = rightEdgeCandidates.min() ?? separatorEngine.currentBoundaries().mainToggleMinX ?? screenMaxX
        let pillsOnScreen = catalogService.lastLiveActivityFrames.filter { frame in
            guard let resolvedScreen else { return true }
            return ScreenMenuBarBounds.quartzScreen(for: frame) === resolvedScreen
        }
        let leftFloor = NativeOverflowPlanner.computeEffectiveLeftBarrierX(
            screenMinX: screenMinX,
            screenMaxX: screenMaxX,
            notchRightX: resolvedScreen?.auxiliaryTopRightArea.map { Double($0.minX) + 2.0 },
            frontmostAppMenuRightX: catalogService.frontmostAppMenuRightEdge(on: resolvedScreen).map(Double.init),
            liveActivityFramesOnScreen: pillsOnScreen,
            referenceRightX: visibleLeftmostX
        ) ?? (resolvedScreen?.auxiliaryTopRightArea.map { Double($0.minX) + 2.0 } ?? (screenMinX + 2.0))
        let available = visibleLeftmostX - leftFloor - 16.0
        return (hiddenIDs.count, available, needed)
    }

    private func shouldFallbackInlineExpandToFloatingBar() -> Bool {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let headroom = inlineExpansionHeadroom(on: screen)
        guard headroom.hiddenCount > 0 else { return false }
        return headroom.available < headroom.needed
    }

    private func evaluateBigScreenAutoExpandIfNeeded() {
        guard settings.showHiddenItemsOnBigScreen else {
            if didAutoExpandForBigScreen {
                didAutoExpandForBigScreen = false
                if displayMode == .hiddenExpandedInline {
                    setDisplayMode(.collapsed)
                }
            }
            return
        }
        guard !isReordering, !isFocusModeActive else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let width = Double(screen?.frame.width ?? 0)
        let hasNotch = screen?.auxiliaryTopRightArea != nil
        let isBigFlatScreen = !hasNotch && width >= settings.bigScreenMinWidth
        if isBigFlatScreen && !didAutoExpandForBigScreen && displayMode == .collapsed {
            let headroom = inlineExpansionHeadroom(on: screen)
            if headroom.available >= headroom.needed + 44.0 {
                didAutoExpandForBigScreen = true
                setDisplayMode(.hiddenExpandedInline, allowFloatingBarFallback: false)
            }
        } else if !isBigFlatScreen && didAutoExpandForBigScreen {
            didAutoExpandForBigScreen = false
            if displayMode == .hiddenExpandedInline {
                setDisplayMode(.collapsed)
            }
        }
    }

    private func handleMenuBarEmptyAreaLeftClick(at appKitPoint: NSPoint, clickCount: Int) {
        let mode = settings.emptyMenuBarClickMode
        guard mode != .disabled, !isReordering else { return }
        if mode == .singleClick && clickCount != 1 { return }
        if mode == .doubleClick && clickCount < 2 { return }
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(appKitPoint, $0.frame, false) }) else {
            return
        }
        let barHeight = max(24.0, screen.frame.maxY - screen.visibleFrame.maxY)
        guard appKitPoint.y >= screen.frame.maxY - barHeight && appKitPoint.y <= screen.frame.maxY else {
            return
        }
        let qX = Double(appKitPoint.x)
        let leftEdge: Double = {
            if let appMenuMax = catalogService.frontmostAppMenuRightEdge(on: screen),
               Double(appMenuMax) >= Double(screen.frame.minX),
               Double(appMenuMax) <= Double(screen.frame.maxX) {
                return Double(appMenuMax) + 28.0
            }
            return Double(screen.frame.minX) + Double(screen.frame.width) * 0.34
        }()
        let rightEdgeCandidates: [Double] = {
            var c: [Double] = []
            if let auxR = screen.auxiliaryTopRightArea {
                c.append(Double(auxR.minX))
            }
            for item in items where !item.isOffscreen && ScreenMenuBarBounds.isOnscreen(item.bounds) {
                if ScreenMenuBarBounds.quartzScreen(for: item.bounds.cgRect) === screen {
                    c.append(item.bounds.x)
                }
            }
            for frame in catalogService.lastLiveActivityFrames where ScreenMenuBarBounds.quartzScreen(for: frame) === screen {
                c.append(Double(frame.minX))
            }
            for frame in catalogService.lastOverflowIndicatorFrames where ScreenMenuBarBounds.quartzScreen(for: frame) === screen {
                c.append(Double(frame.minX))
            }
            for frame in separatorEngine.liveVisibleStatusItemFramesInCG() where ScreenMenuBarBounds.quartzScreen(for: frame) === screen {
                c.append(Double(frame.minX))
            }
            return c
        }()
        let rightEdge = (rightEdgeCandidates.min() ?? Double(screen.frame.maxX) - 240.0) - 18.0
        guard rightEdge > leftEdge + 24.0, qX >= leftEdge, qX <= rightEdge else {
            return
        }
        if settings.activeProfile.preferFloatingBar {
            toggleFloatingBar()
        } else {
            toggleInlineHiddenSection()
        }
    }

    func resetHotkeysToDefaults() {
        settings.commandBarHotkey = .defaultCommandBar
        settings.toggleHiddenHotkey = .defaultToggleHidden
        settings.toggleFloatingBarHotkey = .defaultToggleFloatingBar
        settings.toggleOrganizeHotkey = .defaultToggleOrganize
        settings.toggleFocusModeHotkey = .defaultToggleFocusMode
        settings.perItemHotkeys.removeAll()
        settings.menuBarQuickHideGesture = .optionRightClick
        saveSettings()
    }

    private func updateMenuBarStylingOverlay(boundaries: DividerBoundaries) {
        let shouldShow = (settings.menuBarStyling.isEnabled && settings.menuBarStyling.style != .none)
            || settings.menuBarStyling.roundTopScreenCorners
        guard shouldShow else {
            appearanceOverlay.update(
                styling: settings.menuBarStyling,
                visibleRightItemFrames: [],
                leftAppMenuMaxX: nil
            )
            return
        }
        var rightFrames: [CGRect] = []
        for item in items where !item.isOffscreen && ScreenMenuBarBounds.isOnscreen(item.bounds) {
            rightFrames.append(item.bounds.cgRect)
        }
        rightFrames.append(contentsOf: catalogService.lastLiveActivityFrames)
        rightFrames.append(contentsOf: catalogService.lastOverflowIndicatorFrames)
        rightFrames.append(contentsOf: separatorEngine.liveVisibleStatusItemFramesInCG())
        let leftMenuInfo = (settings.menuBarStyling.style == .separatePills)
            ? catalogService.frontmostAppMenuInfo()
            : nil

        appearanceOverlay.update(
            styling: settings.menuBarStyling,
            visibleRightItemFrames: rightFrames,
            leftAppMenuMaxX: leftMenuInfo.map { Double($0.rightEdgeX) },
            leftAppMenuDisplayID: leftMenuInfo?.displayID
        )
    }

    private func evaluateOverflowProtectionIfNeeded(boundaries: DividerBoundaries) {
        guard settings.enableOverflowProtection, !isReordering, !isTemporarilyActivatingItem else {
            return
        }

        if displayMode == .hiddenExpandedInline {
            // .hiddenExpandedInline: NEVER snap back to .collapsed and NEVER toggle app activation policy
            // (stealing focus / flashing Dock on macOS 27).
            setTemporaryAppMenusHidden(false)
            return
        }

        if displayMode == .collapsed {
            setTemporaryAppMenusHidden(false)
            guard automaticOverflowBundleIDs.isEmpty && isOverflowCollapsed else {
                return
            }
            let screen = NSScreen.main ?? NSScreen.screens.first
            let geometry = effectiveLeftBarrierAndScreenMaxX()
            let effectiveLeftBarrier = geometry.leftBarrierX ?? Double(screen?.frame.minX ?? 0.0)
            if effectiveLeftBarrier + 220.0 < (boundaries.mainToggleMinX ?? 9999) {
                isOverflowCollapsed = false
                preOverflowMode = nil
            }
            return
        }

        if displayMode == .allExpandedForOrganizing {
            if isSettingsWindowOpen || isOnboardingWindowOpen {
                setTemporaryAppMenusHidden(false)
                return
            }
            // While organizing all items, automatically hide frontmost app's left menus (Ice pattern)
            // instead of collapsing out from under the user.
            let screen = NSScreen.main ?? NSScreen.screens.first
            let geometry = effectiveLeftBarrierAndScreenMaxX()
            let effectiveLeftBarrier = geometry.leftBarrierX ?? Double(screen?.frame.minX ?? 0.0)
            let sawNativeOverflow = catalogService.lastScanSawOverflowIndicator
            let visibleItems = items.filter {
                !$0.isOffscreen
                    && ScreenMenuBarBounds.isOnscreen($0.bounds)
                    && (screen == nil || ScreenMenuBarBounds.quartzScreen(for: $0.bounds.cgRect) === screen)
            }
            let leftmostVisible = visibleItems.map(\.bounds.x).min() ?? boundaries.mainToggleMinX ?? 9999
            let nearCollision = (geometry.leftBarrierX != nil && leftmostVisible <= effectiveLeftBarrier + 24.0) || sawNativeOverflow
            setTemporaryAppMenusHidden(nearCollision)
        }
    }

    private func cancelShowForUpdatesReveal(restoreHiding: Bool) {
        showForUpdatesGeneration &+= 1
        showForUpdatesTask?.cancel()
        showForUpdatesTask = nil
        let hadGlobalLease = (showForUpdatesNativeLease != nil || showForUpdatesCCLease != nil)
        let hadBundleLease = (!showForUpdatesNativeBundleLeases.isEmpty || !showForUpdatesCCBundleLeases.isEmpty)
        if let nativeLease = showForUpdatesNativeLease {
            showForUpdatesNativeLease = nil
            nativeHidingService.endGlobalSuspension(nativeLease, triggerImmediateReconcile: false)
        }
        if let ccLease = showForUpdatesCCLease {
            showForUpdatesCCLease = nil
            controlCenterVisibilityService.endGlobalSuspension(ccLease, triggerImmediateReconcile: false)
        }
        for lease in showForUpdatesNativeBundleLeases {
            nativeHidingService.endTemporaryReveal(lease, triggerImmediateReconcile: false)
        }
        showForUpdatesNativeBundleLeases.removeAll()
        for lease in showForUpdatesCCBundleLeases {
            controlCenterVisibilityService.endTemporaryReveal(lease, triggerImmediateReconcile: false)
        }
        showForUpdatesCCBundleLeases.removeAll()

        if restoreHiding && (hadGlobalLease || hadBundleLease || !separatorEngine.isNativeHidingActive) && displayMode == .collapsed {
            separatorEngine.isNativeHidingActive = shouldSeparatorUseNativeHiding
            syncNativeHidingIfNeeded()
            separatorEngine.applyMode(.collapsed)
        }
    }

    private func handleShowForUpdates(changedItems: [MenuBarItemSnapshot]) {
        guard !isBootstrappingHiddenGlyphs else { return }
        DiagnosticRecorder.shared.record(
            .hiding,
            "Auto-reveal triggered by Show for Updates",
            metadata: [
                "preferFloatingBar": "\(settings.activeProfile.preferFloatingBar)",
                "changedItems": changedItems.map(\.key.canonicalID).joined(separator: ",")
            ]
        )
        showForUpdatesGeneration &+= 1
        let expectedGen = showForUpdatesGeneration
        showForUpdatesTask?.cancel()

        if settings.activeProfile.preferFloatingBar {
            if showForUpdatesNativeLease != nil || showForUpdatesCCLease != nil
                || !showForUpdatesNativeBundleLeases.isEmpty || !showForUpdatesCCBundleLeases.isEmpty {
                cancelShowForUpdatesReveal(restoreHiding: false)
            }
            if !isFloatingBarVisible {
                activePinnedSubBarGroupID = nil
                pendingFloatingBarGroupFilterID = nil
                pendingFloatingBarAnchorRect = nil
                pendingFloatingBarOpenedFromSubBar = false
                isFloatingBarOpenedByShowForUpdates = true
                onRequestShowFloatingBar?()
                isFloatingBarVisible = true
            }
        } else if effectiveHidingEngine == .assessmentMode {
            // Reveal ONLY the updated app(s) via per-bundle temporary leases (no global suspension or `/` divider flash).
            let targetBundles = Set(changedItems.map(\.bundleIdentifier).filter { !$0.isEmpty })
            for bid in targetBundles {
                let lease = nativeHidingService.beginTemporaryReveal(bundleID: bid, triggerImmediateReconcile: false)
                showForUpdatesNativeBundleLeases.append(lease)
            }
            if targetBundles.isEmpty {
                separatorEngine.applyMode(.hiddenExpandedInline)
            } else {
                syncNativeHidingIfNeeded()
            }
        } else if effectiveHidingEngine == .controlCenterNative {
            let targetBundles = Set(changedItems.map(\.bundleIdentifier).filter { !$0.isEmpty })
            for bid in targetBundles {
                let lease = controlCenterVisibilityService.beginTemporaryReveal(bundleID: bid, triggerImmediateReconcile: false)
                showForUpdatesCCBundleLeases.append(lease)
            }
            if targetBundles.isEmpty {
                separatorEngine.applyMode(.hiddenExpandedInline)
            } else {
                syncNativeHidingIfNeeded()
            }
        } else {
            separatorEngine.applyMode(.hiddenExpandedInline)
        }

        let duration = max(2.0, settings.showForUpdates.revealSeconds)
        showForUpdatesTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled,
                  let self,
                  self.showForUpdatesGeneration == expectedGen else {
                return
            }
            self.showForUpdatesTask = nil
            if self.settings.activeProfile.preferFloatingBar {
                if self.isFloatingBarOpenedByShowForUpdates {
                    self.isFloatingBarOpenedByShowForUpdates = false
                    self.onRequestHideFloatingBar?()
                    self.isFloatingBarVisible = false
                }
            } else {
                self.cancelShowForUpdatesReveal(restoreHiding: true)
            }
        }
    }

    private func handleContextChanged(_ newContext: SystemContextSnapshot) {
        if lastEvaluatedContext?.frontmostBundleIdentifier != newContext.frontmostBundleIdentifier {
            catalogService.invalidateFrontmostAppMenuCache()
        }
        currentSystemContext = newContext
        let deactivated = TriggerEvaluator.newlyDeactivatedTriggers(
            triggers: settings.triggers,
            previous: lastEvaluatedContext,
            current: newContext
        )
        let fired = TriggerEvaluator.newlyActivatedTriggers(
            triggers: settings.triggers,
            previous: lastEvaluatedContext,
            current: newContext
        )
        lastEvaluatedContext = newContext

        for trigger in deactivated {
            if let saved = triggerSavedStates.removeValue(forKey: trigger.id) {
                switch saved.appliedAction {
                case .switchProfile(let appliedProfileID):
                    let newerProfileKeys = triggerSavedStates.compactMap { (key, val) -> (UUID, UInt64)? in
                        if case .switchProfile = val.appliedAction, val.activationSeq > saved.activationSeq {
                            return (key, val.activationSeq)
                        }
                        return nil
                    }.sorted { $0.1 < $1.1 }
                    if let nextKey = newerProfileKeys.first(where: { triggerSavedStates[$0.0]?.previousProfileID == appliedProfileID })?.0 {
                        triggerSavedStates[nextKey]?.previousProfileID = saved.previousProfileID
                    } else if newerProfileKeys.isEmpty,
                              settings.activeProfileId == appliedProfileID,
                              saved.previousProfileID != appliedProfileID,
                              settings.profiles.contains(where: { $0.id == saved.previousProfileID }) {
                        switchProfile(to: saved.previousProfileID)
                    }
                case .revealHiddenSection, .collapseHiddenSection:
                    let expectedMode: SeparatorDisplayMode = (saved.appliedAction == .revealHiddenSection) ? .hiddenExpandedInline : .collapsed
                    let newerModeKeys = triggerSavedStates.compactMap { (key, val) -> (UUID, UInt64)? in
                        switch val.appliedAction {
                        case .revealHiddenSection, .collapseHiddenSection:
                            return val.activationSeq > saved.activationSeq ? (key, val.activationSeq) : nil
                        default:
                            return nil
                        }
                    }.sorted { $0.1 < $1.1 }
                    if let nextKey = newerModeKeys.first(where: { triggerSavedStates[$0.0]?.previousDisplayMode == expectedMode })?.0 {
                        triggerSavedStates[nextKey]?.previousDisplayMode = saved.previousDisplayMode
                    } else if newerModeKeys.isEmpty && displayMode == expectedMode && displayMode != saved.previousDisplayMode {
                        setDisplayMode(saved.previousDisplayMode)
                    }
                case .openFloatingBar:
                    let newerFloatingKeys = triggerSavedStates.compactMap { (key, val) -> (UUID, UInt64)? in
                        if case .openFloatingBar = val.appliedAction, val.activationSeq > saved.activationSeq {
                            return (key, val.activationSeq)
                        }
                        return nil
                    }.sorted { $0.1 < $1.1 }
                    if let nextKey = newerFloatingKeys.first?.0 {
                        if triggerSavedStates[nextKey]?.wasFloatingBarVisible == true {
                            triggerSavedStates[nextKey]?.wasFloatingBarVisible = saved.wasFloatingBarVisible
                        }
                    } else if !saved.wasFloatingBarVisible && isFloatingBarVisible {
                        onRequestHideFloatingBar?()
                        isFloatingBarVisible = false
                    }
                }
            }
        }

        for trigger in fired {
            if trigger.restorationPolicy == .restorePrevious && triggerSavedStates[trigger.id] == nil {
                let seq = nextTriggerActivationSeq
                nextTriggerActivationSeq &+= 1
                triggerSavedStates[trigger.id] = TriggerSavedState(
                    activationSeq: seq,
                    appliedAction: trigger.action,
                    previousProfileID: settings.activeProfileId,
                    previousDisplayMode: displayMode,
                    wasFloatingBarVisible: isFloatingBarVisible
                )
            }
            switch trigger.action {
            case .switchProfile(let profileId):
                if profileId != settings.activeProfileId {
                    switchProfile(to: profileId)
                }
            case .revealHiddenSection:
                setDisplayMode(.hiddenExpandedInline)
            case .collapseHiddenSection:
                setDisplayMode(.collapsed)
            case .openFloatingBar:
                if !isFloatingBarVisible {
                    toggleFloatingBar()
                }
            }
        }

        evaluateBigScreenAutoExpandIfNeeded()
        evaluateOverflowProtectionIfNeeded(boundaries: separatorEngine.currentBoundaries())
        updateMenuBarStylingOverlay(boundaries: separatorEngine.currentBoundaries())
    }

    private func handleHoverTrigger() {
        guard !isCommandBarVisible,
              !hasActiveTemporaryActivationSession,
              !isReordering else { return }
        if settings.activeProfile.preferFloatingBar {
            if !isFloatingBarVisible {
                DiagnosticRecorder.shared.record(.hiding, "Auto-reveal triggered by hover", metadata: ["target": "floatingBar"])
                toggleFloatingBar()
            }
        } else if displayMode == .collapsed {
            DiagnosticRecorder.shared.record(.hiding, "Auto-reveal triggered by hover", metadata: ["target": "hiddenExpandedInline"])
            setDisplayMode(.hiddenExpandedInline)
        }
    }

    private func handleScrollTrigger(deltaY: CGFloat) {
        guard !hasActiveTemporaryActivationSession, !isReordering else { return }
        if deltaY < -3 {
            if settings.activeProfile.preferFloatingBar {
                if !isFloatingBarVisible {
                    DiagnosticRecorder.shared.record(.hiding, "Auto-reveal triggered by scroll", metadata: ["target": "floatingBar", "deltaY": String(format: "%.1f", deltaY)])
                    toggleFloatingBar()
                }
            } else if displayMode == .collapsed {
                DiagnosticRecorder.shared.record(.hiding, "Auto-reveal triggered by scroll", metadata: ["target": "hiddenExpandedInline", "deltaY": String(format: "%.1f", deltaY)])
                setDisplayMode(.hiddenExpandedInline)
            }
        } else if deltaY > 3 {
            if isFloatingBarVisible {
                onRequestHideFloatingBar?()
                isFloatingBarVisible = false
            } else if displayMode != .collapsed {
                guard Date().timeIntervalSince(lastExplicitExpandAt) >= 2.0 else { return }
                setDisplayMode(.collapsed)
            }
        }
    }

    private func installInlineOutsideClickMonitorIfNeeded() {
        removeInlineOutsideClickMonitor()
        let installedAt = Date()
        guard displayMode == .hiddenExpandedInline,
              settings.activeProfile.autoCollapseEnabled,
              !isSettingsWindowOpen else { return }
        inlineOutsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Ignore the click that triggered the expansion itself (menu item clicks land below the menu bar).
                guard Date().timeIntervalSince(installedAt) > 2.5 else { return }
                guard let self, self.displayMode == .hiddenExpandedInline,
                      self.settings.activeProfile.autoCollapseEnabled,
                      !self.isSettingsWindowOpen,
                      !self.isReordering, !self.isTemporarilyActivatingItem else { return }
                let mouse = NSEvent.mouseLocation
                if NSApp.windows.contains(where: { $0.isVisible && NSMouseInRect(mouse, $0.frame, false) }) {
                    return
                }
                let inMenuBar = ScreenMenuBarBounds.isAppKitPointInMenuBar(mouse, bandHeight: 42.0)
                if inMenuBar {
                    // User clicked inside the menu bar itself — keep expanded and reset countdown cleanly.
                    self.scheduleAutoCollapseIfNeeded()
                } else {
                    // Clicked outside menu bar (including finishing an action in another app) — collapse smoothly.
                    try? await Task.sleep(for: .milliseconds(320))
                    guard self.displayMode == .hiddenExpandedInline,
                          self.settings.activeProfile.autoCollapseEnabled,
                          !self.isSettingsWindowOpen,
                          !self.isReordering, !self.isTemporarilyActivatingItem else { return }
                    self.setDisplayMode(.collapsed)
                }
            }
        }
    }

    private func removeInlineOutsideClickMonitor() {
        if let inlineOutsideClickMonitor {
            NSEvent.removeMonitor(inlineOutsideClickMonitor)
            self.inlineOutsideClickMonitor = nil
        }
    }

    private func isPointerInActiveMenuBarOrFloatingBar() -> Bool {
        if isPointerInsideFloatingBarProvider?() == true {
            return true
        }
        let mouse = NSEvent.mouseLocation
        return ScreenMenuBarBounds.isAppKitPointInMenuBar(mouse, bandHeight: 42.0)
    }

    func scheduleAutoCollapseIfNeeded() {
        autoCollapseTask?.cancel()
        removeInlineOutsideClickMonitor()

        let profile = settings.activeProfile
        guard profile.autoCollapseEnabled else { return }

        let shouldAutoCollapseFloating = isFloatingBarVisible
        let shouldAutoCollapseInline = (displayMode == .hiddenExpandedInline) && !isSettingsWindowOpen
        guard shouldAutoCollapseFloating || shouldAutoCollapseInline else { return }

        if shouldAutoCollapseInline {
            installInlineOutsideClickMonitorIfNeeded()
        }

        let delaySeconds = max(2.0, profile.autoCollapseDelay)
        autoCollapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled, let self else { return }

            // Wait gracefully while the pointer is hovering over the menu bar or Floating Bar,
            // then collapse promptly once the cursor leaves.
            var waitedWhileHovering = false
            while !Task.isCancelled && (self.isReordering || self.isTemporarilyActivatingItem || self.isPointerInActiveMenuBarOrFloatingBar()) {
                waitedWhileHovering = true
                try? await Task.sleep(for: .seconds(0.8))
            }
            if waitedWhileHovering {
                try? await Task.sleep(for: .seconds(1.2))
            }
            guard !Task.isCancelled else { return }

            if self.isFloatingBarVisible && !(self.isPointerInsideFloatingBarProvider?() ?? false) {
                self.onRequestHideFloatingBar?()
                self.isFloatingBarVisible = false
            }
            if self.displayMode == .hiddenExpandedInline && !self.isReordering && !self.isSettingsWindowOpen {
                self.setDisplayMode(.collapsed)
            }
        }
    }

    private func handleMenuBarWindowListChanged() {
        catalogService.invalidateKnownEmptyPIDs()
        windowChangeDebounceTask?.cancel()
        windowChangeDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self, !self.isReordering else { return }
            await self.refreshCatalog(captureSnapshots: self.isAnySnapshotUIOpen)
        }
    }

    private func handleApplicationTerminated(pid: Int32, bundleID: String?) {
        RunningAppCache.shared.recordTermination(pid: pid)
        invalidateCatalogScanDetectors()
        catalogService.invalidateKnownEmptyPIDs(pid: pid)
        launchProbeTasksByPID[pid]?.task.cancel()
        launchProbeTasksByPID.removeValue(forKey: pid)
        if let bundleID, !bundleID.isEmpty {
            clearLaunchProtection(forBundleID: bundleID)
            clearLaunchGlyphCaptureGrace(forBundleID: bundleID)
            automaticOverflowBundleIDs.remove(bundleID)
            catalogService.pruneTransientCaches(forTerminatedBundleID: bundleID)
        }
        lastKnownItemsByCanonicalKey = lastKnownItemsByCanonicalKey.filter { _, snap in
            if snap.pid == pid { return false }
            if let bid = bundleID, snap.bundleIdentifier == bid { return false }
            return true
        }
        Task { @MainActor [weak self] in
            guard let self, !self.isReordering else { return }
            await self.refreshCatalog(captureSnapshots: self.isSettingsWindowOpen || self.isFloatingBarVisible)
        }
    }

    private func isLikelyStandaloneMenuBarAppCandidate(_ app: NSRunningApplication, bundleID: String) -> Bool {
        guard app.activationPolicy != .prohibited,
              !bundleID.isEmpty,
              !bundleID.hasPrefix("com.apple.") else {
            return false
        }
        let lower = bundleID.lowercased()
        return !lower.contains(".helper")
            && !lower.contains(".plugin")
            && !lower.contains(".renderer")
            && !lower.contains(".extension")
    }

    private func hasSavedRuleOrDirectCompanion(forBundleID bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        if savedSectionPreference(forBundleID: bundleID) != nil {
            return true
        }
        let lower = bundleID.lowercased()
        if persistedTopologyByBundleLower[lower] != nil {
            return true
        }
        return persistedTopologyByBundleLower.keys.contains {
            BundleIdentityMatcher.isDirectCompanionHelper($0, lower)
        }
    }

    private func shouldIgnoreLaunchNotification(_ app: NSRunningApplication, bundleID: String) -> Bool {
        MenuBarLaunchFilter.shouldIgnoreLaunch(
            bundleIdentifier: bundleID,
            bundlePath: app.bundleURL?.path,
            isProhibitedPolicy: app.activationPolicy == .prohibited,
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            hasSavedRuleOrCompanion: hasSavedRuleOrDirectCompanion(forBundleID: bundleID)
        )
    }

    private func handleApplicationWillLaunch(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        if pid > 0 {
            guard pid != ProcessInfo.processInfo.processIdentifier else { return }
            catalogService.invalidateKnownEmptyPIDs(pid: pid)
        }
        guard let bundleID = app.bundleIdentifier,
              !bundleID.isEmpty,
              !shouldIgnoreLaunchNotification(app, bundleID: bundleID) else {
            return
        }
        if bundleID.lowercased().hasPrefix("com.apple.") {
            return
        }

        let savedSection = savedSectionPreference(forBundleID: bundleID)
        if savedSection == nil || savedSection == .alwaysShown {
            let now = Date()
            recentlyLaunchedBundleIDs[bundleID] = now
            for appBid in RunningAppCache.shared.bundleIDs {
                if BundleIdentityMatcher.areRelated(bundleID, appBid),
                   savedSectionPreference(forBundleID: appBid) == nil || savedSectionPreference(forBundleID: appBid) == .alwaysShown {
                    recentlyLaunchedBundleIDs[appBid] = now
                    automaticOverflowBundleIDs.remove(appBid)
                }
            }
            automaticOverflowBundleIDs.remove(bundleID)
            syncNativeHidingIfNeeded()
        } else {
            // Saved as .hidden / .alwaysHidden: if no cached menu bar glyph exists yet, allow a brief
            // launch capture grace window so its real monochrome status icon is captured before concealing.
            grantLaunchGlyphCaptureGrace(forBundleID: bundleID)
            syncNativeHidingIfNeeded()
        }
    }

    private func handleApplicationLaunched(_ app: NSRunningApplication) {
        RunningAppCache.shared.recordLaunch(app)
        invalidateCatalogScanDetectors()
        let pid = app.processIdentifier
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return }
        catalogService.invalidateKnownEmptyPIDs(pid: pid)
        let bundleID = app.bundleIdentifier ?? ""
        if !bundleID.isEmpty {
            attemptedCompatBootstrapBundlesThisSession.remove(bundleID)
            let launchedLower = bundleID.lowercased()
            bootstrapAttemptCountsByBundleLower.removeValue(forKey: launchedLower)
            attemptedDriftHealBundlesForCurrentCycle.remove(launchedLower)
            for bid in RunningAppCache.shared.bundleIDs where BundleIdentityMatcher.isDirectCompanionHelper(bid, bundleID) {
                attemptedCompatBootstrapBundlesThisSession.remove(bid)
                bootstrapAttemptCountsByBundleLower.removeValue(forKey: bid.lowercased())
                attemptedDriftHealBundlesForCurrentCycle.remove(bid.lowercased())
            }
            for savedKey in settings.activeProfile.itemSections.keys {
                let savedBid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: savedKey)
                if !savedBid.isEmpty && BundleIdentityMatcher.isDirectCompanionHelper(savedBid, bundleID) {
                    bootstrapAttemptCountsByBundleLower.removeValue(forKey: savedBid.lowercased())
                }
            }
        }
        if shouldIgnoreLaunchNotification(app, bundleID: bundleID) {
            return
        }
        if bundleID.lowercased().hasPrefix("com.apple.") {
            launchProbeTasksByPID[pid]?.task.cancel()
            let probeToken = UUID()
            let task = Task { @MainActor [weak self] in
                defer {
                    if self?.launchProbeTasksByPID[pid]?.id == probeToken {
                        self?.launchProbeTasksByPID.removeValue(forKey: pid)
                    }
                }
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self, !app.isTerminated else { return }
                await self.refreshCatalog(captureSnapshots: self.isAnySnapshotUIOpen)
            }
            launchProbeTasksByPID[pid] = (probeToken, task)
            return
        }

        let initialSavedSection = savedSectionPreference(forBundleID: bundleID)
        var grantedHiddenLaunchGrace = false
        if !bundleID.isEmpty && (initialSavedSection == nil || initialSavedSection == .alwaysShown) {
            let now = Date()
            recentlyLaunchedBundleIDs[bundleID] = now
            for appBid in RunningAppCache.shared.bundleIDs {
                if BundleIdentityMatcher.areRelated(bundleID, appBid),
                   savedSectionPreference(forBundleID: appBid) == nil || savedSectionPreference(forBundleID: appBid) == .alwaysShown {
                    recentlyLaunchedBundleIDs[appBid] = now
                    automaticOverflowBundleIDs.remove(appBid)
                }
            }
            automaticOverflowBundleIDs.remove(bundleID)
        } else if !bundleID.isEmpty {
            grantLaunchGlyphCaptureGrace(forBundleID: bundleID)
            grantedHiddenLaunchGrace = (pendingLaunchGlyphCaptureUntilByBundleLower[bundleID.lowercased()] != nil)
        }
        syncNativeHidingIfNeeded()

        let launchedAppRootPrefix: String? = {
            guard let path = app.bundleURL?.path, !path.isEmpty else { return nil }
            return path.hasSuffix("/") ? path : "\(path)/"
        }()

        launchProbeTasksByPID[pid]?.task.cancel()
        let probeToken = UUID()
        let probeTask = Task { @MainActor [weak self] in
            defer {
                if self?.launchProbeTasksByPID[pid]?.id == probeToken {
                    self?.launchProbeTasksByPID.removeValue(forKey: pid)
                }
                if grantedHiddenLaunchGrace, let self, !bundleID.isEmpty {
                    self.clearLaunchGlyphCaptureGrace(forBundleID: bundleID)
                    self.grantConcealmentTransitionGrace(forBundles: [bundleID], duration: 1.8)
                    self.syncNativeHidingIfNeeded()
                }
            }
            let isNativeMode = (self?.effectiveHidingEngine != .classicSpacer)

            if isNativeMode {
                // In macOS 27 Native Mode, cover both fast native apps (~0.35s) and slow Electron/Qt/helper-launcher
                // apps (~3-8s) before MenuBarAgent finishes connecting their status item scene.
                let cumulativeProbeDelaysMs: [UInt64] = [350, 750, 1200, 2000, 3500] // ~0.35s, 1.1s, 2.3s, 4.3s, 7.8s
                for (idx, delayMs) in cumulativeProbeDelaysMs.enumerated() {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled, let self, !app.isTerminated else { return }

                    RunningAppCache.shared.invalidate()
                    self.catalogService.invalidateKnownEmptyPIDs()

                    var candidatePIDs: Set<Int32> = [pid]
                    let appPathsByLower = RunningAppCache.shared.appPathsByBundleLower
                    if !bundleID.isEmpty || launchedAppRootPrefix != nil {
                        for entry in RunningAppCache.shared.entriesByPID.values {
                            guard let entryBid = entry.bundleIdentifier, !entryBid.isEmpty else { continue }
                            let matchesBundle = !bundleID.isEmpty && (
                                entryBid.caseInsensitiveCompare(bundleID) == .orderedSame
                                || BundleIdentityMatcher.isDirectCompanionHelper(entryBid, bundleID)
                            )
                            let sharesAppBundle: Bool = {
                                guard let rootPrefix = launchedAppRootPrefix,
                                      let entryPath = appPathsByLower[entryBid.lowercased()] else { return false }
                                return entryPath.hasPrefix(rootPrefix)
                            }()
                            if matchesBundle || sharesAppBundle {
                                candidatePIDs.insert(entry.pid)
                            }
                        }
                    }
                    let exposesStatusItem = candidatePIDs.contains { self.catalogService.hasMenuBarStatusItem(pid: $0) }
                    let isFinalProbe = (idx == cumulativeProbeDelaysMs.count - 1)
                    if !exposesStatusItem
                        && !isFinalProbe
                        && !grantedHiddenLaunchGrace
                        && self.savedSectionPreference(forBundleID: bundleID) == nil
                        && !self.isAnySnapshotUIOpen
                        && !self.catalogService.lastScanSawOverflowIndicator {
                        continue
                    }

                    let needsGlyphCapture = exposesStatusItem && (
                        self.isAnySnapshotUIOpen
                        || (!bundleID.isEmpty && !self.catalogService.hasCachedGlyph(forBundleID: bundleID))
                    )
                    self.syncNativeHidingIfNeeded()
                    await self.refreshCatalog(captureSnapshots: needsGlyphCapture)

                    if self.catalogService.lastScanSawOverflowIndicator {
                        self.recomputeAutomaticOverflowIfNeeded(expectedIncomingWidth: 0)
                        self.syncNativeHidingIfNeeded()
                        try? await Task.sleep(for: .milliseconds(240))
                        await self.refreshCatalog(captureSnapshots: needsGlyphCapture)
                    }

                    let matched = self.items.filter {
                        $0.pid == pid
                            || (!bundleID.isEmpty && ($0.bundleIdentifier == bundleID || BundleIdentityMatcher.isDirectCompanionHelper($0.bundleIdentifier, bundleID)))
                    }
                    let savedSec = self.savedSectionPreference(forBundleID: bundleID)

                    if let visibleMatch = matched.first(where: { !$0.isOffscreen }) {
                        let hasGlyph = (self.liveSnapshotIfAvailable(for: visibleMatch) != nil)
                        let shouldAutoHideNewItem = (savedSec == nil && self.settings.newItemsDefaultSection == .hidden)
                        if shouldAutoHideNewItem && (hasGlyph || idx == cumulativeProbeDelaysMs.count - 1) {
                            self.moveItem(visibleMatch, to: .hidden)
                            return
                        }
                        if let savedSec, savedSec != .alwaysShown {
                            if hasGlyph || !needsGlyphCapture {
                                // Captured real glyph (or already cached) — immediately re-conceal via defer.
                                return
                            }
                        } else if !shouldAutoHideNewItem && (hasGlyph || !needsGlyphCapture) {
                            return
                        }
                    } else if let savedSec, savedSec != .alwaysShown, !matched.isEmpty, (!grantedHiddenLaunchGrace || !needsGlyphCapture) {
                        return
                    }
                }
                return
            }

            // Classic Divider Mode: probe twice (0.75s & 2.0s) to catch both fast Cocoa apps and slower Electron/Qt status-bar apps.
            for delayMs in [750 as UInt64, 1250 as UInt64] {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, let self else { return }
                guard !app.isTerminated else { return }

                let savedSectionForBundle = self.savedSectionPreference(forBundleID: bundleID)
                let hasStatusItem = self.catalogService.hasMenuBarStatusItem(pid: pid)
                let needsClassicCapture = self.isAnySnapshotUIOpen
                    || (!bundleID.isEmpty && !self.catalogService.hasCachedGlyph(forBundleID: bundleID))
                if !hasStatusItem && savedSectionForBundle == nil {
                    let isCandidate = self.isLikelyStandaloneMenuBarAppCandidate(app, bundleID: bundleID)
                    if isCandidate {
                        let quickScan = await self.catalogService.scanMenuBarItems(
                            boundaries: self.separatorEngine.currentBoundaries(),
                            ownWindowNumbers: self.separatorEngine.ownStatusWindowNumbers(),
                            profile: self.settings.activeProfile,
                            ignoreDividerGeometryForSavedRules: (self.effectiveHidingEngine != .classicSpacer),
                            defaultSectionForUnsaved: self.settings.newItemsDefaultSection,
                            onlyPIDs: [pid]
                        )
                        if quickScan.contains(where: { $0.pid == pid || (!bundleID.isEmpty && $0.bundleIdentifier == bundleID) }) {
                            await self.refreshCatalog(captureSnapshots: needsClassicCapture)
                            return
                        }
                        let likelyFolded = self.catalogService.lastScanSawOverflowIndicator
                            || (self.displayMode == .collapsed && !self.separatorEngine.isNativeHidingActive)
                            || self.items.count >= 7
                        if likelyFolded {
                            await self.probeOverflowedMenuBarItemsIfNeeded(force: true, targetBundleID: bundleID)
                            if self.items.contains(where: { $0.pid == pid || (!bundleID.isEmpty && $0.bundleIdentifier == bundleID) }) {
                                return
                            }
                        }
                    }
                    continue
                }

                await self.refreshCatalog(captureSnapshots: needsClassicCapture)

                if self.isAccessibilityGranted && !self.isReordering && !self.isTemporarilyActivatingItem {
                    let matchedItems = self.items.filter { $0.pid == pid || (!bundleID.isEmpty && $0.bundleIdentifier == bundleID) }
                    let desiredSection = savedSectionForBundle ?? .alwaysShown

                    if self.displayMode == .collapsed {
                        if self.separatorEngine.isNativeHidingActive {
                            return
                        }
                        let trappedOffscreen = matchedItems.isEmpty || matchedItems.allSatisfy(\.isOffscreen)
                        if desiredSection == .alwaysShown && trappedOffscreen && self.settings.layoutMode == .live {
                            await self.enqueueReorder { [weak self] in
                                await self?.reconcileNewlyLaunchedAppItems(pid: pid, bundleID: bundleID, targetSection: .alwaysShown)
                            }.value
                            return
                        }
                        if desiredSection != .alwaysShown,
                           self.settings.layoutMode == .live,
                           let wronglyVisible = matchedItems.first(where: { !$0.isOffscreen && $0.isMovable }) {
                            self.moveItem(wronglyVisible, to: desiredSection)
                            return
                        }
                        if !matchedItems.isEmpty {
                            return
                        }
                    } else if !matchedItems.isEmpty {
                        return
                    }
                }
            }
        }
        launchProbeTasksByPID[pid] = (probeToken, probeTask)
    }

    private func savedSectionPreference(forBundleID bundleID: String) -> MenuBarSection? {
        guard !bundleID.isEmpty else { return nil }
        for (key, section) in settings.activeProfile.itemSections {
            let savedBid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
            if savedBid.caseInsensitiveCompare(bundleID) == .orderedSame {
                return section
            }
        }
        var relatedFallback: MenuBarSection?
        for (key, section) in settings.activeProfile.itemSections {
            let savedBid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
            guard !savedBid.isEmpty, BundleIdentityMatcher.areRelated(bundleID, savedBid) else { continue }
            if section != .alwaysShown {
                return section
            }
            relatedFallback = section
        }
        return relatedFallback
    }

    /// Briefly reveals the bar to discover & place a newly launched app's status item into its target section
    /// (so brand-new menu bar apps never stay trapped offscreen behind the collapsed divider on macOS 27).
    private func reconcileNewlyLaunchedAppItems(pid: Int32, bundleID: String, targetSection: MenuBarSection) async {
        guard !isReordering, !isTemporarilyActivatingItem else { return }
        let priorMode = displayMode
        isReordering = true
        defer {
            isReordering = false
            if self.displayMode == priorMode {
                self.separatorEngine.applyMode(priorMode)
            }
        }

        separatorEngine.applyMode(.hiddenExpandedInline)
        try? await Task.sleep(for: .milliseconds(220))
        await refreshCatalog(captureSnapshots: true)

        let discovered = items.filter {
            ($0.pid == pid || (!bundleID.isEmpty && $0.bundleIdentifier == bundleID))
                && !$0.isOffscreen
                && $0.isMovable
        }
        guard !discovered.isEmpty else { return }

        let targetItem = discovered[0]
        updateProfileRule(for: targetItem.key, section: targetSection)

        let boundaries = separatorEngine.currentBoundaries()
        if let mainMinX = boundaries.mainToggleMinX, targetSection == .alwaysShown, targetItem.bounds.midX < mainMinX {
            _ = await reorderService.moveItem(
                targetItem,
                to: .alwaysShown,
                catalog: catalogService,
                separatorEngine: separatorEngine,
                activeProfile: settings.activeProfile,
                systemMenuBarPrefs: systemMenuBarPrefs
            )
            try? await Task.sleep(for: .milliseconds(160))
        }

        if priorMode == .collapsed && self.displayMode == .collapsed {
            separatorEngine.applyMode(.collapsed)
            try? await Task.sleep(for: .milliseconds(160))
        }
        isReordering = false
        await refreshCatalog(captureSnapshots: true)
    }

    private func startLightweightRefreshLoop() {
        backgroundScanTask?.cancel()
        backgroundScanTask = Task {
            var elapsedMs = 0
            var fullCatalogElapsedMs = 0
            var watchedPollElapsedMs = 0
            while !Task.isCancelled {
                if systemMonitor.isSessionInactive {
                    break
                }
                let previewVisible = isLivePreviewVisiblyOpen
                let needsFocusBannerWatch = nativeHidingService.isAssertionActive
                let needsWatchedUpdatesPoll = !previewVisible
                    && settings.showForUpdates.isEnabled
                    && displayMode == .collapsed
                let strategy = platformStrategy
                let powerMultiplier = systemMonitor.isOnBatteryOrLowPower ? 3 : 1
                let baseIdleStepMs = strategy.idleFullScanIntervalMs * powerMultiplier
                let watchedPollIntervalMs = 15000 * powerMultiplier
                let sleepStepMs = (needsFocusBannerWatch || previewVisible)
                    ? 5000
                    : (needsWatchedUpdatesPoll ? watchedPollIntervalMs : baseIdleStepMs)

                try? await Task.sleep(for: .milliseconds(sleepStepMs))
                guard !Task.isCancelled, !systemMonitor.isSessionInactive else { break }
                elapsedMs += sleepStepMs
                fullCatalogElapsedMs += sleepStepMs
                watchedPollElapsedMs += sleepStepMs

                // Detect external Focus changes (Sleep schedule, iPhone sync, Siri, shortcuts) ONLY in Assessment Mode.
                if nativeHidingService.isAssertionActive
                    && !isReordering
                    && !isTemporarilyActivatingItem
                    && !isBootstrappingHiddenGlyphs
                    && !isProbingSystemFocus {
                    let bannerVisible = MenuBarCatalogService.isSystemFocusBannerVisible()
                    if bannerVisible && !sawFocusBannerPreviously {
                        sawFocusBannerPreviously = true
                        if Date().timeIntervalSince(lastFocusBannerProbeAt) >= 3.0 {
                            lastFocusBannerProbeAt = Date()
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled else { break }
                            await probeSystemFocusStateAfterControlCenterInteraction()
                        }
                    } else if !bannerVisible && sawFocusBannerPreviously {
                        sawFocusBannerPreviously = false
                    }
                } else {
                    sawFocusBannerPreviously = false
                }

                let targetFullIntervalMs = previewVisible ? 5000 : baseIdleStepMs
                let shouldRunFullScan = (previewVisible ? elapsedMs : fullCatalogElapsedMs) >= targetFullIntervalMs
                if !shouldRunFullScan {
                    if needsWatchedUpdatesPoll
                        && watchedPollElapsedMs >= watchedPollIntervalMs
                        && !isReordering
                        && !isBootstrappingHiddenGlyphs
                        && !isTemporarilyActivatingItem {
                        watchedPollElapsedMs = 0
                        let changed = await catalogService.pollWatchedHiddenItemsForAXUpdates(
                            items: items,
                            watchConfig: settings.showForUpdates
                        )
                        if !changed.isEmpty && displayMode == .collapsed && settings.showForUpdates.isEnabled {
                            handleShowForUpdates(changedItems: changed)
                        }
                    }
                    continue
                }
                elapsedMs = 0
                fullCatalogElapsedMs = 0
                watchedPollElapsedMs = 0

                if !isReordering {
                    let allowBgCapture = previewVisible
                        && displayMode != .allExpandedForOrganizing
                        && !catalogService.lastOverflowIsExpanded
                        && !catalogService.lastLiveActivityIsExpanded
                        && !catalogService.isLiveActivityTransitioning
                        && !isProbingSystemFocus
                    let needsSnapshotRefresh: Bool
                    if allowBgCapture {
                        let windowsChanged = windowChangeDetector.hasChanged(comparedTo: await catalogService.currentMenuBarWindowSignatureAsync())
                        let hasStaleGlyph = items.contains {
                            !$0.isOffscreen && (catalogService.needsFreshGlyph(for: $0.key.canonicalID, maxAgeSeconds: 180.0)
                                || catalogService.hasVisualSignatureChangedEligibleForRecapture($0))
                        }
                        needsSnapshotRefresh = windowsChanged || hasStaleGlyph
                    } else {
                        needsSnapshotRefresh = false
                    }
                    await refreshCatalog(captureSnapshots: needsSnapshotRefresh, isPeriodicIdleTick: true)
                }
            }
        }
    }
}
