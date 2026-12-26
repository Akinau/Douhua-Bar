import AppKit
import DouhuaBarCore

enum SeparatorDisplayMode: Equatable {
    case collapsed
    case hiddenExpandedInline
    case allExpandedForOrganizing
}

/// Manages Douhua Bar's live NSStatusItems (main trigger button, section dividers, and custom spacers)
/// with native macOS 27 MenuBarAgent overflow sizing and zero blank-gap hiding.
@MainActor
final class StatusBarSeparatorEngine: NSObject {
    private(set) var mainToggleItem: NSStatusItem?
    private(set) var hiddenDividerItem: NSStatusItem?
    private(set) var alwaysHiddenDividerItem: NSStatusItem?
    private var focusMirrorItem: NSStatusItem?
    private var spacerItems: [UUID: NSStatusItem] = [:]
    private var groupFolderItems: [UUID: NSStatusItem] = [:]

    var onMainToggleLeftClick: ((_ optionPressed: Bool) -> Void)?
    var onMainToggleCrowdedOffscreen: (() -> Void)?
    var onPinnedGroupClicked: ((UUID, NSRect?) -> Void)?
    var onToggleHiddenInline: (() -> Void)?
    var onOpenFloatingBar: (() -> Void)?
    var onOpenCommandBar: (() -> Void)?
    var onToggleFocusMode: (() -> Void)?
    var onFocusMirrorClick: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenPermissionHUD: (() -> Void)?
    var onSwitchProfile: ((UUID) -> Void)?
    var onSelectLanguage: ((AppLanguage) -> Void)?
    var onResetMenuBar: (() -> Void)?
    var onQuitRequested: (() -> Void)?
    var onMenuBarAppearanceChanged: ((Bool) -> Void)?
    var quickManageItemsProvider: (() -> [(item: MenuBarItemSnapshot, icon: NSImage)])?
    var onQuickToggleItem: ((MenuBarItemSnapshot) -> Void)?
    var newItemsDefaultSectionProvider: (() -> MenuBarSection)?
    var onSetNewItemsDefaultSection: ((MenuBarSection) -> Void)?
    var hidingEngineProvider: (() -> MacOS27HidingEngine)?
    var onSelectHidingEngine: ((MacOS27HidingEngine) -> Void)?

    private(set) var isMenuBarDark: Bool = false
    private var appearanceObservation: NSKeyValueObservation?
    private var currentMode: SeparatorDisplayMode = .hiddenExpandedInline
    private var currentIconStyle: MainIconStyle = .ellipsis
    private var currentCustomText: String = "豆"
    private var hideMainIcon: Bool = false
    private var availableProfiles: [BarProfile] = []
    private var activeProfileId: UUID?
    private var hasAlwaysHiddenItems: Bool = false
    private var currentLanguage: AppLanguage = .system
    private var l10n: L10n = L10n(language: .system)
    private var isFocusModeActive: Bool = false
    var isNativeHidingActive: Bool = false

    private let expandedDividerLength: CGFloat = 12
    private let legacyCollapsedDividerLength: CGFloat = 10_000

    private let mainAutosave = "DouhuaBar.MainToggle"
    private let hiddenAutosave = "DouhuaBar.HiddenDivider"
    private let alwaysAutosave = "DouhuaBar.AlwaysHiddenDivider"
    private let focusMirrorAutosave = "DouhuaBar.FocusMirror"

    private let defaultMainPreferredOffset: Double = 100
    private let defaultHiddenPreferredOffset: Double = 124
    private let defaultAlwaysPreferredOffset: Double = 920
    private let defaultFocusMirrorPreferredOffset: Double = 76
    private var healOrderTask: Task<Void, Never>?
    private var deferredCollapseTask: Task<Void, Never>?
    private var consecutiveHealAttempts: Int = 0
    private var lastItemCreationDate: Date = .distantPast

    private struct MainToggleVisualSignature: Equatable {
        let isFocusModeActive: Bool
        let iconStyle: MainIconStyle
        let customText: String
        let isExpanded: Bool
        let toolTip: String
    }

    private struct DividerVisualSignature: Equatable {
        let symbol: String?
        let fallbackText: String
        let toolTip: String?
    }

    private var appliedMainToggleSignature: MainToggleVisualSignature?
    private var cachedMainToggleImages: [String: NSImage] = [:]
    private var appliedDividerSignatures: [ObjectIdentifier: DividerVisualSignature] = [:]
    private var cachedDividerImagesBySymbol: [String: NSImage] = [:]
    private var appliedSpacerConfigs: [UUID: SpacerItemConfig] = [:]
    private var cachedPillSpacerImage: NSImage?

    /// True when hidden icons are currently concealed (via MenuBarClientCore native hiding OR collapsed 745pt divider).
    var isPhysicallyCollapsed: Bool {
        if isNativeHidingActive {
            return currentMode == .collapsed
        }
        return (hiddenDividerItem?.length ?? 0) >= 100
    }

    private var isRunningUnderMenuBarAgent: Bool {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
            return true
        }
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.MenuBarAgent"
        }
    }

    func start(with settings: DouhuaBarSettings) {
        updateMetadata(from: settings, focusMode: false)
        preflightStatusItemDefaults()

        if mainToggleItem == nil {
            // Create right-to-left with pre-seeded Preferred Position offsets so MainToggle stays rightmost.
            // Pin main toggle priority to `0x7ffffffe` (Bartender 7 pattern) so cold-start third-party apps
            // never evict Douhua Bar's toggle into the notch.
            let main = makeHighPriorityMainStatusItem(length: NSStatusItem.variableLength)
            main.autosaveName = mainAutosave
            if let button = main.button {
                button.target = self
                button.action = #selector(handleMainToggleClick(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            mainToggleItem = main
            observeMenuBarAppearance(for: main)

            let hiddenDiv = NSStatusBar.system.statusItem(withLength: expandedDividerLength)
            hiddenDiv.autosaveName = hiddenAutosave
            if let button = hiddenDiv.button {
                button.target = self
                button.action = #selector(handleDividerClicked(_:))
            }
            hiddenDividerItem = hiddenDiv

            let alwaysDiv = NSStatusBar.system.statusItem(withLength: expandedDividerLength)
            alwaysDiv.autosaveName = alwaysAutosave
            if let button = alwaysDiv.button {
                button.target = self
                button.action = #selector(handleDividerClicked(_:))
            }
            alwaysHiddenDividerItem = alwaysDiv
            lastItemCreationDate = Date()
        }

        mainToggleItem?.isVisible = !hideMainIcon
        syncSpacers(settings.spacers)
        syncPinnedGroups(settings.activeProfile.groups)

        let initialMode: SeparatorDisplayMode = (settings.hasCompletedOnboarding && settings.startCollapsedOnLaunch)
            ? .collapsed
            : .hiddenExpandedInline
        applyMode(initialMode)
    }

    func applySettings(_ settings: DouhuaBarSettings, mode: SeparatorDisplayMode, focusMode: Bool = false) {
        updateMetadata(from: settings, focusMode: focusMode)
        mainToggleItem?.isVisible = !hideMainIcon
        syncSpacers(settings.spacers)
        syncPinnedGroups(settings.activeProfile.groups)
        applyMode(mode)
    }

    private func makeHighPriorityMainStatusItem(length: CGFloat) -> NSStatusItem {
        let selector = NSSelectorFromString("_statusItemWithLength:withPriority:")
        let statusBar = NSStatusBar.system
        if statusBar.responds(to: selector),
           let method = class_getInstanceMethod(type(of: statusBar), selector) {
            typealias HighPriorityFn = @convention(c) (AnyObject, Selector, CGFloat, Int) -> NSStatusItem
            let fn = unsafeBitCast(method_getImplementation(method), to: HighPriorityFn.self)
            return fn(statusBar, selector, length, 0x7fff_fffe)
        }
        return statusBar.statusItem(withLength: length)
    }

    /// Emergency recovery: resets divider offsets, guarantees MainToggle visibility, and expands all items.
    func forceRestoreAllIconsAndAnchors() {
        consecutiveHealAttempts = 0
        deferredCollapseTask?.cancel()
        healOrderTask?.cancel()
        setFocusMirrorVisible(false, tooltip: "")
        recreatePrimaryStatusItems()
        applyMode(.allExpandedForOrganizing)
    }

    func setFocusMirrorVisible(
        _ visible: Bool,
        icon: NSImage? = nil,
        fallbackSymbolName: String = "moon.fill",
        tooltip: String
    ) {
        if visible {
            let item: NSStatusItem
            if let existing = focusMirrorItem {
                item = existing
            } else {
                let defs = UserDefaults.standard
                let posKey = "NSStatusItem Preferred Position \(focusMirrorAutosave)"
                if defs.object(forKey: posKey) == nil {
                    defs.set(defaultFocusMirrorPreferredOffset, forKey: posKey)
                }
                defs.set(true, forKey: "NSStatusItem Visible \(focusMirrorAutosave)")
                defs.set(true, forKey: "NSStatusItem VisibleCC \(focusMirrorAutosave)")
                let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                created.autosaveName = focusMirrorAutosave
                focusMirrorItem = created
                item = created
            }
            if let button = item.button {
                button.target = self
                button.action = #selector(handleFocusMirrorClicked(_:))
                button.toolTip = tooltip
                button.imageScaling = .scaleProportionallyDown
                if let icon, let copy = icon.copy() as? NSImage {
                    if copy.size.height > 1 {
                        let targetH = min(20.0, max(16.0, copy.size.height))
                        let ratio = targetH / copy.size.height
                        let targetW = min(28.0, max(14.0, copy.size.width * ratio))
                        copy.size = NSSize(width: targetW, height: targetH)
                    } else {
                        copy.size = NSSize(width: 18, height: 18)
                    }
                    copy.isTemplate = icon.isTemplate
                    button.image = copy
                } else {
                    let config = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .medium)
                    let img = NSImage(systemSymbolName: fallbackSymbolName, accessibilityDescription: "Focus")?
                        .withSymbolConfiguration(config)
                    img?.isTemplate = true
                    button.image = img
                }
                button.title = ""
            }
            item.isVisible = true
        } else {
            let defs = UserDefaults.standard
            defs.set(false, forKey: "NSStatusItem Visible \(focusMirrorAutosave)")
            defs.set(false, forKey: "NSStatusItem VisibleCC \(focusMirrorAutosave)")
            if let existing = focusMirrorItem {
                NSStatusBar.system.removeStatusItem(existing)
                focusMirrorItem = nil
            }
        }
    }

    private func preflightStatusItemDefaults() {
        let defs = UserDefaults.standard
        let mainKey = "NSStatusItem Preferred Position \(mainAutosave)"
        let hiddenKey = "NSStatusItem Preferred Position \(hiddenAutosave)"
        let alwaysKey = "NSStatusItem Preferred Position \(alwaysAutosave)"
        let focusKey = "NSStatusItem Preferred Position \(focusMirrorAutosave)"

        let m = defs.object(forKey: mainKey) as? Double
        let h = defs.object(forKey: hiddenKey) as? Double
        let a = defs.object(forKey: alwaysKey) as? Double

        // Trailing offsets in macOS are measured inward from the right edge: smaller = further right.
        // Never overwrite an existing user-placed MainToggle offset just because hiddenDivider stayed at 124.
        let resolvedMain = m ?? defaultMainPreferredOffset
        if m == nil {
            defs.set(resolvedMain, forKey: mainKey)
        }
        let resolvedHidden: Double
        if let h, h > resolvedMain + 8.0 {
            resolvedHidden = h
        } else {
            resolvedHidden = max(defaultHiddenPreferredOffset, resolvedMain + 24.0)
            defs.set(resolvedHidden, forKey: hiddenKey)
        }
        if a == nil || (a! < resolvedHidden + 120.0) {
            defs.set(max(resolvedHidden + 180.0, defaultAlwaysPreferredOffset), forKey: alwaysKey)
        }
        if defs.object(forKey: focusKey) == nil {
            defs.set(defaultFocusMirrorPreferredOffset, forKey: focusKey)
        }

        defs.set(!hideMainIcon, forKey: "NSStatusItem Visible \(mainAutosave)")
        defs.set(!hideMainIcon, forKey: "NSStatusItem VisibleCC \(mainAutosave)")

        for name in [hiddenAutosave, alwaysAutosave] {
            if defs.object(forKey: "NSStatusItem Visible \(name)") == nil {
                defs.set(true, forKey: "NSStatusItem Visible \(name)")
            }
            if defs.object(forKey: "NSStatusItem VisibleCC \(name)") == nil {
                defs.set(true, forKey: "NSStatusItem VisibleCC \(name)")
            }
        }
        if focusMirrorItem == nil {
            defs.set(false, forKey: "NSStatusItem Visible \(focusMirrorAutosave)")
            defs.set(false, forKey: "NSStatusItem VisibleCC \(focusMirrorAutosave)")
        }
    }

    func isMainToggleVisiblyOnscreen(allowCreationGrace: Bool = true) -> Bool {
        if hideMainIcon {
            return true
        }
        if allowCreationGrace,
           Date().timeIntervalSince(lastItemCreationDate) < 2.5,
           let item = mainToggleItem,
           item.isVisible {
            return true
        }
        guard let item = mainToggleItem,
              item.isVisible,
              let win = item.button?.window,
              let frame = frameInCGCoordinates(for: item),
              frame.width >= 2 else {
            return false
        }
        let screen = win.screen ?? NSScreen.main ?? NSScreen.screens.first
        let menuBarVisibleOnScreen = (screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 24.0) >= 18.0
        if menuBarVisibleOnScreen && !win.occlusionState.contains(.visible) {
            return false
        }
        let screenMinX = screen?.frame.minX ?? 0.0
        let screenMaxX = screen?.frame.maxX ?? 1800.0
        let minVisibleX = screen?.auxiliaryTopRightArea?.minX ?? (screenMinX + 4.0)
        return frame.minX >= minVisibleX - 4.0 && frame.maxX <= screenMaxX + 4.0
    }

    func resetMainToggleToVisiblePosition(preferredOffset: Double? = nil) {
        hideMainIcon = false
        consecutiveHealAttempts = 0
        recreatePrimaryStatusItems(preservingMainPosition: false, explicitMainOffset: preferredOffset ?? 220.0)
        applyMode(currentMode)
    }

    private func scheduleHealDividerOrderingCheck() {
        healOrderTask?.cancel()
        healOrderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.healDividerOrderingIfInverted()
        }
    }

    private func healDividerOrderingIfInverted() {
        guard !hideMainIcon else { return }
        let isStillSettling = Date().timeIntervalSince(lastItemCreationDate) < 2.5
        guard !isStillSettling else { return }

        let screen = mainToggleItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenMinX: CGFloat = screen?.frame.minX ?? 0.0
        let minVisibleX: CGFloat = screen?.auxiliaryTopRightArea?.minX ?? (screenMinX + 20.0)
        let mainFrame = frameInCGCoordinates(for: mainToggleItem)
        let hiddenFrame = frameInCGCoordinates(for: hiddenDividerItem)
        let mainVisiblyOnscreen = isMainToggleVisiblyOnscreen(allowCreationGrace: false)

        if isNativeHidingActive && currentMode != .allExpandedForOrganizing {
            if !mainVisiblyOnscreen {
                onMainToggleCrowdedOffscreen?()
                let itemMissing = (mainToggleItem?.isVisible != true)
                    || (mainFrame == nil)
                    || ((mainFrame?.width ?? 0) < 2)
                guard consecutiveHealAttempts < 2 else { return }
                if itemMissing || consecutiveHealAttempts >= 1 {
                    consecutiveHealAttempts += 1
                    recreatePrimaryStatusItems(
                        preservingMainPosition: false,
                        explicitMainOffset: defaultMainPreferredOffset
                    )
                    applyMode(currentMode)
                } else {
                    consecutiveHealAttempts += 1
                    scheduleHealDividerOrderingCheck()
                }
                return
            }
            consecutiveHealAttempts = 0
            return
        }

        // Case 1: MainToggle disappeared or was swallowed offscreen by an inverted/oversized hiddenDivider.
        let mainMissingOrSwallowed: Bool = (mainToggleItem?.isVisible != true)
            || (mainFrame == nil)
            || ((mainFrame?.width ?? 0) < 2)
            || !mainVisiblyOnscreen
            || ((mainFrame?.minX ?? (screenMinX - 100)) < (currentMode == .collapsed ? minVisibleX - 4 : screenMinX - 4))

        // Case 2: Uncollapsed hiddenDivider sits to the right of MainToggle.
        let hiddenInverted: Bool = {
            guard let mX = mainFrame?.minX, let hX = hiddenFrame?.minX,
                  (mainFrame?.width ?? 0) >= 2, (hiddenFrame?.width ?? 0) >= 2,
                  hiddenDividerItem?.isVisible == true,
                  (hiddenDividerItem?.length ?? 0) < 100 else { return false }
            return hX > mX + 2
        }()

        // Case 3: Uncollapsed alwaysHiddenDivider sits to the right of hiddenDivider.
        let alwaysInverted: Bool = {
            guard alwaysHiddenDividerItem?.isVisible == true,
                  let hX = hiddenFrame?.minX,
                  let aFrame = frameInCGCoordinates(for: alwaysHiddenDividerItem),
                  (hiddenFrame?.width ?? 0) >= 2, aFrame.width >= 2,
                  (alwaysHiddenDividerItem?.length ?? 0) < 100 else {
                return false
            }
            return aFrame.minX > hX + 2
        }()

        if mainMissingOrSwallowed || hiddenInverted || alwaysInverted {
            guard consecutiveHealAttempts < 2 else { return }
            consecutiveHealAttempts += 1
            let shouldPreserveMain = !mainMissingOrSwallowed
            recreatePrimaryStatusItems(preservingMainPosition: shouldPreserveMain)
            applyMode(currentMode)
        } else if !isStillSettling {
            consecutiveHealAttempts = 0
        }
    }

    private func recreatePrimaryStatusItems(
        preservingMainPosition: Bool = true,
        explicitMainOffset: Double? = nil
    ) {
        let defs = UserDefaults.standard
        let savedMain = defs.object(forKey: "NSStatusItem Preferred Position \(mainAutosave)") as? Double
        let targetMain = explicitMainOffset ?? (preservingMainPosition ? (savedMain ?? defaultMainPreferredOffset) : defaultMainPreferredOffset)
        let targetHidden = max(defaultHiddenPreferredOffset, targetMain + 24.0)
        let targetAlways = max(defaultAlwaysPreferredOffset, targetHidden + 180.0)

        if let m = mainToggleItem { NSStatusBar.system.removeStatusItem(m) }
        if let h = hiddenDividerItem { NSStatusBar.system.removeStatusItem(h) }
        if let a = alwaysHiddenDividerItem { NSStatusBar.system.removeStatusItem(a) }
        mainToggleItem = nil
        hiddenDividerItem = nil
        alwaysHiddenDividerItem = nil
        appliedMainToggleSignature = nil
        appliedDividerSignatures.removeAll()

        // CRITICAL: removeStatusItem clears NSStatusItem UserDefaults keys on macOS 27.
        // Re-seed all preferred positions & visibility flags AFTER removal and BEFORE recreation.
        defs.set(targetMain, forKey: "NSStatusItem Preferred Position \(mainAutosave)")
        defs.set(targetHidden, forKey: "NSStatusItem Preferred Position \(hiddenAutosave)")
        defs.set(targetAlways, forKey: "NSStatusItem Preferred Position \(alwaysAutosave)")
        for name in [mainAutosave, hiddenAutosave, alwaysAutosave] {
            defs.set(true, forKey: "NSStatusItem Visible \(name)")
            defs.set(true, forKey: "NSStatusItem VisibleCC \(name)")
        }

        let main = makeHighPriorityMainStatusItem(length: NSStatusItem.variableLength)
        main.autosaveName = mainAutosave
        main.button?.target = self
        main.button?.action = #selector(handleMainToggleClick(_:))
        main.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        mainToggleItem = main

        let hiddenDiv = NSStatusBar.system.statusItem(withLength: expandedDividerLength)
        hiddenDiv.autosaveName = hiddenAutosave
        hiddenDiv.button?.target = self
        hiddenDiv.button?.action = #selector(handleDividerClicked(_:))
        hiddenDividerItem = hiddenDiv

        let alwaysDiv = NSStatusBar.system.statusItem(withLength: expandedDividerLength)
        alwaysDiv.autosaveName = alwaysAutosave
        alwaysDiv.button?.target = self
        alwaysDiv.button?.action = #selector(handleDividerClicked(_:))
        alwaysHiddenDividerItem = alwaysDiv

        mainToggleItem?.isVisible = !hideMainIcon
        lastItemCreationDate = Date()
        observeMenuBarAppearance(for: mainToggleItem)
    }

    func currentMenuBarIsDark() -> Bool {
        if let appearance = mainToggleItem?.button?.effectiveAppearance {
            return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        return isMenuBarDark
    }

    private func observeMenuBarAppearance(for statusItem: NSStatusItem?) {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        guard let button = statusItem?.button else { return }

        let initialDark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        isMenuBarDark = initialDark
        onMenuBarAppearanceChanged?(initialDark)

        appearanceObservation = button.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let btn = self.mainToggleItem?.button else { return }
                let dark = btn.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                if self.isMenuBarDark != dark {
                    self.isMenuBarDark = dark
                    self.onMenuBarAppearanceChanged?(dark)
                }
            }
        }
    }

    private func updateMetadata(from settings: DouhuaBarSettings, focusMode: Bool) {
        availableProfiles = settings.profiles
        activeProfileId = settings.activeProfileId
        hasAlwaysHiddenItems = settings.activeProfile.itemSections.values.contains(.alwaysHidden)
        currentIconStyle = settings.mainIconStyle
        currentCustomText = settings.customMainIconText
        hideMainIcon = settings.hideMainStatusIcon
        currentLanguage = settings.language
        l10n = L10n(language: settings.language)
        isFocusModeActive = focusMode
    }

    func applyMode(_ mode: SeparatorDisplayMode) {
        currentMode = mode
        deferredCollapseTask?.cancel()
        deferredCollapseTask = nil

        if !hideMainIcon {
            setStatusItemVisible(mainToggleItem, visible: true, autosaveName: mainAutosave, fallbackOffset: defaultMainPreferredOffset)
        }

        let mainFrame = frameInCGCoordinates(for: mainToggleItem)
        let hiddenFrame = frameInCGCoordinates(for: hiddenDividerItem)
        let alwaysFrame = frameInCGCoordinates(for: alwaysHiddenDividerItem)

        let mainX = mainFrame?.minX
        let hiddenX = hiddenFrame?.minX
        let alwaysX = alwaysFrame?.minX
        let targetScreen = mainToggleItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenMinX: CGFloat = targetScreen?.frame.minX ?? 0.0
        let minVisibleX: CGFloat = targetScreen?.auxiliaryTopRightArea?.minX ?? (screenMinX + 20.0)

        // Never expand hiddenDivider to 745pt unless MainToggle is confirmed onscreen to its right
        // (or MainToggle is intentionally hidden by user preference).
        let mainIsConfirmedOnscreen = hideMainIcon || ((mainX ?? (screenMinX - 100)) >= minVisibleX - 4 && (mainFrame?.width ?? 0) > 2)
        let hiddenIsLeftOfMain: Bool = {
            if hideMainIcon { return true }
            guard let m = mainX, let h = hiddenX else { return false }
            if (hiddenDividerItem?.length ?? 0) > 100 {
                return m >= minVisibleX - 4
            }
            return h < m + 2 || h < screenMinX
        }()
        let safeToCollapseHidden = mainIsConfirmedOnscreen && hiddenIsLeftOfMain

        let safeToCollapseAlways: Bool = {
            guard let h = hiddenX, let a = alwaysX, alwaysHiddenDividerItem?.isVisible == true else { return false }
            return a < h + 2 || a < screenMinX
        }()

        switch mode {
        case .collapsed:
            if isNativeHidingActive {
                // Native macOS 27 hiding conceals items via MenuBarClientCore allowlist:
                // hide divider spacers cleanly so neither `/` nor `<<` overflow appears.
                setStatusItemVisible(alwaysHiddenDividerItem, visible: false, autosaveName: alwaysAutosave, fallbackOffset: defaultAlwaysPreferredOffset)
                setStatusItemVisible(hiddenDividerItem, visible: false, autosaveName: hiddenAutosave, fallbackOffset: defaultHiddenPreferredOffset)
                updateMainToggleAppearance(isExpanded: false)
                scheduleHealDividerOrderingCheck()
                return
            }
            // CRITICAL macOS 27 fix: remove unused alwaysHiddenDivider cleanly so it NEVER renders a 16-34px blank gap.
            setStatusItemVisible(alwaysHiddenDividerItem, visible: false, autosaveName: alwaysAutosave, fallbackOffset: defaultAlwaysPreferredOffset)
            setStatusItemVisible(hiddenDividerItem, visible: true, autosaveName: hiddenAutosave, fallbackOffset: defaultHiddenPreferredOffset)

            if safeToCollapseHidden {
                configureDividerButton(hiddenDividerItem?.button, symbol: nil, toolTip: nil)
                hiddenDividerItem?.length = effectiveCollapsedDividerLength(for: hiddenDividerItem)
            } else {
                hiddenDividerItem?.length = expandedDividerLength
                configureDividerButton(
                    hiddenDividerItem?.button,
                    symbol: "line.diagonal",
                    fallbackText: "│",
                    toolTip: l10n.hiddenDividerTooltip
                )
                // Retry collapsing with progressive settle steps until MenuBarAgent assigns valid frames
                // so cold launch never gets stranded showing the `/` divider uncollapsed.
                deferredCollapseTask = Task { @MainActor [weak self] in
                    let settleDelaysMs: [UInt64] = [150, 220, 320, 450, 600, 750, 950, 1200, 1500]
                    for (idx, delayMs) in settleDelaysMs.enumerated() {
                        try? await Task.sleep(for: .milliseconds(delayMs))
                        guard !Task.isCancelled, let self, self.currentMode == .collapsed else { return }
                        if self.isPhysicallyCollapsed { return }

                        let mFrame = self.frameInCGCoordinates(for: self.mainToggleItem)
                        let hFrame = self.frameInCGCoordinates(for: self.hiddenDividerItem)
                        let retryScreen = self.mainToggleItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
                        let retryMinX: CGFloat = retryScreen?.frame.minX ?? screenMinX
                        let retryFloorX: CGFloat = retryScreen?.auxiliaryTopRightArea?.minX ?? (retryMinX + 20.0)
                        let mainReady = self.hideMainIcon || ((mFrame?.minX ?? (retryMinX - 100)) >= retryFloorX - 4 && (mFrame?.width ?? 0) > 2)
                        let hiddenLeftOfMain: Bool = {
                            if self.hideMainIcon { return true }
                            guard let m = mFrame?.minX, let h = hFrame?.minX else { return false }
                            return h < m + 2 || h < retryMinX
                        }()

                        if mainReady && hiddenLeftOfMain {
                            self.configureDividerButton(self.hiddenDividerItem?.button, symbol: nil, toolTip: nil)
                            self.hiddenDividerItem?.length = self.effectiveCollapsedDividerLength(for: self.hiddenDividerItem)
                            self.updateMainToggleAppearance(isExpanded: false)
                            return
                        }

                        if idx == 3 || idx == 6 {
                            self.healDividerOrderingIfInverted()
                        }
                    }
                }
            }
            updateMainToggleAppearance(isExpanded: !safeToCollapseHidden)

        case .hiddenExpandedInline:
            if isNativeHidingActive {
                setStatusItemVisible(alwaysHiddenDividerItem, visible: false, autosaveName: alwaysAutosave, fallbackOffset: defaultAlwaysPreferredOffset)
                setStatusItemVisible(hiddenDividerItem, visible: false, autosaveName: hiddenAutosave, fallbackOffset: defaultHiddenPreferredOffset)
                updateMainToggleAppearance(isExpanded: true)
                scheduleHealDividerOrderingCheck()
                return
            }
            setStatusItemVisible(hiddenDividerItem, visible: true, autosaveName: hiddenAutosave, fallbackOffset: defaultHiddenPreferredOffset)
            hiddenDividerItem?.length = expandedDividerLength
            configureDividerButton(
                hiddenDividerItem?.button,
                symbol: "line.diagonal",
                fallbackText: "│",
                toolTip: l10n.hiddenDividerTooltip
            )

            let screen = mainToggleItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
            let hasNotch = (screen?.auxiliaryTopRightArea != nil)
            let canIsolateSafely: Bool = {
                guard !isNativeHidingActive,
                      hasAlwaysHiddenItems && safeToCollapseAlways,
                      let aX = alwaysX, let hX = hiddenX,
                      aX <= hX - 48 else { return false }
                guard hasNotch else { return true }
                // On notched Macs, only isolate alwaysHidden inline if both dividers sit well clear of the notch.
                if let auxMinX = screen?.auxiliaryTopRightArea?.minX {
                    return aX >= auxMinX + 48 && hX >= auxMinX + 140
                }
                return false
            }()

            if canIsolateSafely {
                setStatusItemVisible(alwaysHiddenDividerItem, visible: true, autosaveName: alwaysAutosave, fallbackOffset: defaultAlwaysPreferredOffset)
                configureDividerButton(alwaysHiddenDividerItem?.button, symbol: nil, toolTip: nil)
                alwaysHiddenDividerItem?.length = effectiveCollapsedDividerLength(for: alwaysHiddenDividerItem)
            } else {
                // Avoid squeezing expanded .hidden items across the notch; alwaysHidden remains accessible in FloatingBar / CommandBar.
                setStatusItemVisible(alwaysHiddenDividerItem, visible: false, autosaveName: alwaysAutosave, fallbackOffset: defaultAlwaysPreferredOffset)
            }
            updateMainToggleAppearance(isExpanded: true)

        case .allExpandedForOrganizing:
            setStatusItemVisible(hiddenDividerItem, visible: true, autosaveName: hiddenAutosave, fallbackOffset: defaultHiddenPreferredOffset)
            setStatusItemVisible(alwaysHiddenDividerItem, visible: true, autosaveName: alwaysAutosave, fallbackOffset: defaultAlwaysPreferredOffset)

            hiddenDividerItem?.length = expandedDividerLength
            alwaysHiddenDividerItem?.length = expandedDividerLength
            configureDividerButton(
                hiddenDividerItem?.button,
                symbol: "line.diagonal",
                fallbackText: "│",
                toolTip: l10n.hiddenDividerTooltip
            )
            configureDividerButton(
                alwaysHiddenDividerItem?.button,
                symbol: "archivebox",
                fallbackText: "║",
                toolTip: l10n.alwaysHiddenDividerTooltip
            )
            updateMainToggleAppearance(isExpanded: true)
        }

        scheduleHealDividerOrderingCheck()
    }

    /// Computes macOS 27 MenuBarAgent-compatible collapse width.
    /// Empirically verified on macOS 27.2.1: lengths below ~(auxRight.width - 55) leave
    /// `menu-bar-overflow-indicator` (`>>`) visible next to mainToggle.
    private func effectiveCollapsedDividerLength(for dividerItem: NSStatusItem?) -> CGFloat {
        guard isRunningUnderMenuBarAgent else {
            return legacyCollapsedDividerLength
        }

        let targetScreen = dividerItem?.button?.window?.screen
            ?? mainToggleItem?.button?.window?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen = targetScreen else {
            return 760
        }

        let screenMinX = screen.frame.minX
        let mainMinX = frameInCGCoordinates(for: mainToggleItem)?.minX
        let divMaxX = frameInCGCoordinates(for: dividerItem)?.maxX
        let effectiveRightX: CGFloat = {
            if let d = divMaxX, (dividerItem?.length ?? 0) < 100, d > screenMinX + 120 {
                return d
            }
            if let m = mainMinX, m > screenMinX + 120 {
                return m - 8
            }
            return screen.frame.maxX - 240
        }()

        if let auxRight = screen.auxiliaryTopRightArea {
            let minNoChevron = max(740.0, Double(auxRight.width) - 45.0)
            let neededToCrossNotch = Double(effectiveRightX - auxRight.minX) + 220.0
            let maxSafe = min(Double(auxRight.width) + 20.0, 820.0)
            return CGFloat(min(max(minNoChevron, neededToCrossNotch), maxSafe))
        }

        let barHalfSpan = (effectiveRightX - screen.frame.minX) * 0.62
        return CGFloat(min(max(640.0, Double(barHalfSpan)), 820.0))
    }

    func liveVisibleStatusItemFramesInCG() -> [CGRect] {
        var candidates: [NSStatusItem?] = [mainToggleItem, focusMirrorItem]
        for spacer in spacerItems.values {
            candidates.append(spacer)
        }
        for folder in groupFolderItems.values {
            candidates.append(folder)
        }
        var frames: [CGRect] = []
        for item in candidates {
            guard let item, item.isVisible, item.length < 100,
                  let frame = frameInCGCoordinates(for: item),
                  frame.width > 0.5, frame.width < 120.0, frame.height > 4.0 else {
                continue
            }
            frames.append(frame)
        }
        return frames
    }

    func isPointInOwnTriggerButton(_ appKitPoint: NSPoint) -> Bool {
        if let mainFrame = mainToggleItem?.button?.window?.frame,
           mainToggleItem?.isVisible == true,
           NSMouseInRect(appKitPoint, mainFrame, false) {
            return true
        }
        for folder in groupFolderItems.values where folder.isVisible {
            if let folderFrame = folder.button?.window?.frame,
               NSMouseInRect(appKitPoint, folderFrame, false) {
                return true
            }
        }
        return false
    }

    private func setStatusItemVisible(
        _ item: NSStatusItem?,
        visible: Bool,
        autosaveName: String,
        fallbackOffset: Double
    ) {
        guard let item else { return }
        let key = "NSStatusItem Preferred Position \(autosaveName)"
        let defs = UserDefaults.standard

        if visible {
            if defs.object(forKey: key) == nil {
                defs.set(fallbackOffset, forKey: key)
            }
            defs.set(true, forKey: "NSStatusItem Visible \(autosaveName)")
            defs.set(true, forKey: "NSStatusItem VisibleCC \(autosaveName)")
            if !item.isVisible {
                item.isVisible = true
            }
        } else {
            if item.isVisible {
                let saved = defs.object(forKey: key)
                item.isVisible = false
                if let saved {
                    defs.set(saved, forKey: key)
                } else {
                    defs.set(fallbackOffset, forKey: key)
                }
            }
            defs.set(false, forKey: "NSStatusItem Visible \(autosaveName)")
            defs.set(false, forKey: "NSStatusItem VisibleCC \(autosaveName)")
        }
    }

    func updateMainToggleAppearance(isExpanded: Bool) {
        guard let button = mainToggleItem?.button else { return }
        let trimmedText = currentCustomText.trimmingCharacters(in: .whitespacesAndNewlines)
        let signature = MainToggleVisualSignature(
            isFocusModeActive: isFocusModeActive,
            iconStyle: currentIconStyle,
            customText: trimmedText,
            isExpanded: isExpanded,
            toolTip: l10n.mainButtonTooltip
        )
        guard appliedMainToggleSignature != signature else { return }
        appliedMainToggleSignature = signature

        if isFocusModeActive {
            button.title = ""
            let cacheKey = "focus::moon.fill"
            let img: NSImage?
            if let cached = cachedMainToggleImages[cacheKey] {
                img = cached
            } else {
                let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
                let created = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: "Douhua Bar Focus")?.withSymbolConfiguration(config)
                created?.isTemplate = true
                if let created { cachedMainToggleImages[cacheKey] = created }
                img = created
            }
            button.image = img
        } else if currentIconStyle == .douhuaBowl {
            button.title = ""
            let cacheKey = "bowl::\(isExpanded)"
            if let cached = cachedMainToggleImages[cacheKey] {
                button.image = cached
            } else {
                let created = makeDouhuaBowlTemplateIcon(isExpanded: isExpanded)
                cachedMainToggleImages[cacheKey] = created
                button.image = created
            }
        } else if currentIconStyle == .custom {
            button.image = nil
            button.title = trimmedText.isEmpty ? "豆" : String(trimmedText.prefix(4))
            button.font = .systemFont(ofSize: 12, weight: .semibold)
        } else {
            button.title = ""
            let symbolName = currentIconStyle.sfSymbolName(isExpanded: isExpanded)
            let cacheKey = "sym::\(symbolName)"
            let img: NSImage?
            if let cached = cachedMainToggleImages[cacheKey] {
                img = cached
            } else {
                let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
                let created = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Douhua Bar")?.withSymbolConfiguration(config)
                created?.isTemplate = true
                if let created { cachedMainToggleImages[cacheKey] = created }
                img = created
            }
            button.image = img
        }
        button.toolTip = l10n.mainButtonTooltip
    }

    private func makeDouhuaBowlTemplateIcon(isExpanded: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // Rounded douhua bowl silhouette
            let bowl = NSBezierPath()
            bowl.move(to: NSPoint(x: 2.2, y: 8.5))
            bowl.line(to: NSPoint(x: 15.8, y: 8.5))
            bowl.curve(to: NSPoint(x: 11.8, y: 3.2), controlPoint1: NSPoint(x: 15.4, y: 4.8), controlPoint2: NSPoint(x: 13.6, y: 3.2))
            bowl.line(to: NSPoint(x: 6.2, y: 3.2))
            bowl.curve(to: NSPoint(x: 2.2, y: 8.5), controlPoint1: NSPoint(x: 4.4, y: 3.2), controlPoint2: NSPoint(x: 2.6, y: 4.8))
            bowl.close()
            bowl.lineWidth = 1.4
            if isExpanded {
                bowl.stroke()
            } else {
                bowl.fill()
            }

            // Soft douhua dome & pearls on top
            let dome = NSBezierPath()
            dome.move(to: NSPoint(x: 4.0, y: 9.2))
            dome.curve(to: NSPoint(x: 14.0, y: 9.2), controlPoint1: NSPoint(x: 5.5, y: 14.8), controlPoint2: NSPoint(x: 12.5, y: 14.8))
            dome.lineWidth = 1.4
            dome.lineCapStyle = .round
            dome.stroke()

            for x in [6.3, 9.0, 11.7] {
                NSBezierPath(ovalIn: NSRect(x: x - 0.85, y: 10.0, width: 1.7, height: 1.7)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    func currentBoundaries() -> DividerBoundaries {
        let mainFrame = mainToggleItem?.isVisible == true ? frameInCGCoordinates(for: mainToggleItem) : nil
        let hiddenFrame = hiddenDividerItem?.isVisible == true ? frameInCGCoordinates(for: hiddenDividerItem) : nil
        let alwaysFrame = alwaysHiddenDividerItem?.isVisible == true ? frameInCGCoordinates(for: alwaysHiddenDividerItem) : nil

        let isHiddenCollapsed = (hiddenDividerItem?.length ?? 0) > 100
        let isAlwaysCollapsed = (alwaysHiddenDividerItem?.length ?? 0) > 100

        // On macOS 27 MenuBarAgent, a collapsed 745pt divider reports a virtual frame extending past screen.maxX.
        // Anchor collapsed boundary strictly at mainToggle.minX so onscreen items to the right of mainToggle stay .alwaysShown.
        let effectiveHiddenMaxX: Double? = isHiddenCollapsed
            ? mainFrame.map { Double($0.minX) }
            : hiddenFrame.map { Double($0.maxX) }
        let effectiveHiddenMinX: Double? = isHiddenCollapsed
            ? mainFrame.map { Double($0.minX) - 2.0 }
            : hiddenFrame.map { Double($0.minX) }

        let effectiveAlwaysMaxX: Double? = isAlwaysCollapsed
            ? nil
            : alwaysFrame.map { Double($0.maxX) }
        let effectiveAlwaysMinX: Double? = isAlwaysCollapsed
            ? nil
            : alwaysFrame.map { Double($0.minX) }

        return DividerBoundaries(
            hiddenDividerMaxX: effectiveHiddenMaxX,
            hiddenDividerMinX: effectiveHiddenMinX,
            alwaysHiddenDividerMaxX: effectiveAlwaysMaxX,
            alwaysHiddenDividerMinX: effectiveAlwaysMinX,
            mainToggleMinX: mainFrame.map { Double($0.minX) }
        )
    }

    func ownStatusWindowNumbers() -> Set<UInt32> {
        var ids = Set<UInt32>()
        let items: [NSStatusItem?] = [mainToggleItem, hiddenDividerItem, alwaysHiddenDividerItem, focusMirrorItem]
            + Array(spacerItems.values)
            + Array(groupFolderItems.values)
        for item in items {
            if let winNum = item?.button?.window?.windowNumber,
               let cgID = UInt32(exactly: winNum),
               cgID > 0 {
                ids.insert(cgID)
            }
        }
        return ids
    }

    private func frameInCGCoordinates(for statusItem: NSStatusItem?) -> CGRect? {
        guard let window = statusItem?.button?.window,
              let screenHeight = NSScreen.screens.first?.frame.height else {
            return nil
        }
        let appKitFrame = window.frame
        let cgY = screenHeight - appKitFrame.maxY
        return CGRect(x: appKitFrame.origin.x, y: cgY, width: appKitFrame.width, height: appKitFrame.height)
    }

    private func configureDividerButton(
        _ button: NSStatusBarButton?,
        symbol: String?,
        fallbackText: String = "",
        toolTip: String?
    ) {
        guard let button else { return }
        let key = ObjectIdentifier(button)
        let signature = DividerVisualSignature(symbol: symbol, fallbackText: fallbackText, toolTip: toolTip)
        guard appliedDividerSignatures[key] != signature else { return }
        appliedDividerSignatures[key] = signature

        button.toolTip = toolTip
        if let symbol {
            let img: NSImage?
            if let cached = cachedDividerImagesBySymbol[symbol] {
                img = cached
            } else {
                let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                let created = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
                created?.isTemplate = true
                if let created { cachedDividerImagesBySymbol[symbol] = created }
                img = created
            }
            if let img {
                button.image = img
                button.title = ""
            } else {
                button.image = nil
                button.title = fallbackText
            }
            button.alphaValue = 0.65
        } else {
            button.image = nil
            button.title = ""
        }
    }

    private func syncSpacers(_ configs: [SpacerItemConfig]) {
        let configuredIDs = Set(configs.map(\.id))

        // Permanently deleted spacers: remove status item AND clean orphaned UserDefaults keys.
        for (id, item) in spacerItems where !configuredIDs.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            spacerItems.removeValue(forKey: id)
            appliedSpacerConfigs.removeValue(forKey: id)
            let autosave = "DouhuaBar.Spacer.\(id.uuidString)"
            UserDefaults.standard.removeObject(forKey: "NSStatusItem Visible \(autosave)")
            UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position \(autosave)")
        }

        for (idx, config) in configs.enumerated() {
            if !config.isEnabled {
                // Keep disabled spacer instance hidden so macOS preserves its Cmd+Drag Preferred Position.
                if let existing = spacerItems[config.id] {
                    existing.isVisible = false
                }
                continue
            }
            let item: NSStatusItem
            if let existing = spacerItems[config.id] {
                item = existing
            } else {
                let autosave = "DouhuaBar.Spacer.\(config.id.uuidString)"
                let visibleKey = "NSStatusItem Visible \(autosave)"
                let positionKey = "NSStatusItem Preferred Position \(autosave)"
                if UserDefaults.standard.object(forKey: visibleKey) == nil {
                    UserDefaults.standard.set(true, forKey: visibleKey)
                }
                if UserDefaults.standard.object(forKey: positionKey) == nil {
                    UserDefaults.standard.set(Double(112 + idx * 18), forKey: positionKey)
                }
                let created = NSStatusBar.system.statusItem(withLength: CGFloat(config.width))
                created.autosaveName = autosave
                spacerItems[config.id] = created
                item = created
            }
            item.isVisible = true
            let minConfigured = CGFloat(max(8, min(config.width, 80)))
            let targetLength: CGFloat
            if config.style == .customText {
                let trimmed = config.customText.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = trimmed.isEmpty ? "✦" : String(trimmed.prefix(8))
                let textWidth = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width
                targetLength = max(minConfigured, min(140, ceil(textWidth) + 10))
            } else {
                targetLength = minConfigured
            }
            if abs(item.length - targetLength) > 0.25 {
                item.length = targetLength
            }
            if let button = item.button {
                button.target = self
                button.action = #selector(handleDividerClicked(_:))
                button.toolTip = l10n.hiddenDividerTooltip
                if appliedSpacerConfigs[config.id] != config {
                    appliedSpacerConfigs[config.id] = config
                    applySpacerAppearance(button: button, config: config)
                }
            }
        }
    }

    func syncPinnedGroups(_ groups: [BarItemGroup]) {
        let pinned = groups.filter { $0.pinAsMenuBarFolder && !$0.canonicalIDs.isEmpty }
        let pinnedIDs = Set(pinned.map(\.id))

        for (id, item) in groupFolderItems where !pinnedIDs.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            groupFolderItems.removeValue(forKey: id)
            let autosave = "DouhuaBar.GroupFolder.\(id.uuidString)"
            UserDefaults.standard.removeObject(forKey: "NSStatusItem Visible \(autosave)")
            UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position \(autosave)")
        }

        for (idx, group) in pinned.enumerated() {
            let item: NSStatusItem
            if let existing = groupFolderItems[group.id] {
                item = existing
            } else {
                let autosave = "DouhuaBar.GroupFolder.\(group.id.uuidString)"
                if UserDefaults.standard.object(forKey: "NSStatusItem Visible \(autosave)") == nil {
                    UserDefaults.standard.set(true, forKey: "NSStatusItem Visible \(autosave)")
                }
                if UserDefaults.standard.object(forKey: "NSStatusItem Preferred Position \(autosave)") == nil {
                    UserDefaults.standard.set(Double(150 + idx * 24), forKey: "NSStatusItem Preferred Position \(autosave)")
                }
                let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                created.autosaveName = autosave
                groupFolderItems[group.id] = created
                item = created
            }
            item.isVisible = true
            if let button = item.button {
                button.target = self
                button.action = #selector(handlePinnedGroupClicked(_:))
                button.sendAction(on: [.leftMouseUp])
                button.identifier = NSUserInterfaceItemIdentifier(group.id.uuidString)
                button.toolTip = group.name
                let symbol = group.folderIconSymbol.isEmpty ? group.iconName : group.folderIconSymbol
                if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: group.name)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) {
                    img.isTemplate = true
                    button.image = img
                    button.title = ""
                } else {
                    button.image = nil
                    button.title = String(group.name.prefix(2))
                }
            }
        }
    }

    @objc private func handlePinnedGroupClicked(_ sender: NSStatusBarButton) {
        guard let rawID = sender.identifier?.rawValue,
              let groupID = UUID(uuidString: rawID) else {
            return
        }
        let anchorRect: NSRect? = sender.window.map { win in
            win.convertToScreen(sender.convert(sender.bounds, to: nil))
        }
        onPinnedGroupClicked?(groupID, anchorRect)
    }

    private func applySpacerAppearance(button: NSStatusBarButton, config: SpacerItemConfig) {
        button.image = nil
        button.title = ""
        button.alphaValue = 0.72
        switch config.style {
        case .blank:
            break
        case .verticalLine:
            button.title = "│"
            button.font = .systemFont(ofSize: 12, weight: .light)
        case .dot:
            button.title = "•"
            button.font = .systemFont(ofSize: 12, weight: .bold)
        case .pill:
            if cachedPillSpacerImage == nil {
                let img = NSImage(systemSymbolName: "capsule.portrait.fill", accessibilityDescription: "Spacer")?
                    .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
                img?.isTemplate = true
                cachedPillSpacerImage = img
            }
            button.image = cachedPillSpacerImage
        case .customText:
            let trimmed = config.customText.trimmingCharacters(in: .whitespacesAndNewlines)
            button.title = trimmed.isEmpty ? "✦" : String(trimmed.prefix(8))
            button.font = .systemFont(ofSize: 11, weight: .medium)
        }
    }

    @objc private func handleMainToggleClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            onMainToggleLeftClick?(false)
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
            return
        }

        let optionPressed = event.modifierFlags.contains(.option)
        onMainToggleLeftClick?(optionPressed)
    }

    @objc private func handleDividerClicked(_ sender: Any?) {
        showContextMenu(from: sender as? NSStatusBarButton)
    }

    private func showContextMenu(from anchorButton: NSStatusBarButton? = nil) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let toggleTitle = currentMode == .collapsed ? l10n.menuRevealHidden : l10n.menuCollapseHidden
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHidden), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let floatingItem = NSMenuItem(title: l10n.menuOpenFloatingBar, action: #selector(menuOpenFloatingBar), keyEquivalent: "")
        floatingItem.target = self
        menu.addItem(floatingItem)

        let commandItem = NSMenuItem(title: l10n.menuOpenCommandBar, action: #selector(menuOpenCommandBar), keyEquivalent: "")
        commandItem.target = self
        menu.addItem(commandItem)

        let focusTitle = isFocusModeActive ? l10n.menuFocusModeOff : l10n.menuFocusModeOn
        let focusItem = NSMenuItem(title: focusTitle, action: #selector(menuToggleFocusMode), keyEquivalent: "")
        focusItem.target = self
        menu.addItem(focusItem)

        let showAllTitle = currentMode == .allExpandedForOrganizing ? l10n.menuShowAllOff : l10n.menuShowAllOn
        let showAllItem = NSMenuItem(title: showAllTitle, action: #selector(menuToggleAllOrganize), keyEquivalent: "")
        showAllItem.target = self
        menu.addItem(showAllItem)

        menu.addItem(.separator())

        let quickItems = quickManageItemsProvider?() ?? []
        if !quickItems.isEmpty {
            let quickParent = NSMenuItem(title: l10n.quickManageSubmenuTitle, action: nil, keyEquivalent: "")
            let quickSubmenu = NSMenu()
            let hintItem = NSMenuItem(title: l10n.optionRightClickHint, action: nil, keyEquivalent: "")
            hintItem.isEnabled = false
            quickSubmenu.addItem(hintItem)
            quickSubmenu.addItem(.separator())
            for entry in quickItems {
                let title = entry.item.displayName
                let mItem = NSMenuItem(title: title, action: #selector(menuToggleQuickItem(_:)), keyEquivalent: "")
                mItem.target = self
                mItem.representedObject = entry.item
                mItem.state = (entry.item.section == .alwaysShown) ? .on : .off
                let iconCopy = (entry.icon.copy() as? NSImage) ?? entry.icon
                let h: CGFloat = 16.0
                let w: CGFloat = iconCopy.size.height > 1
                    ? min(36.0, max(16.0, h * (iconCopy.size.width / iconCopy.size.height)))
                    : 16.0
                iconCopy.size = NSSize(width: w, height: h)
                mItem.image = iconCopy
                quickSubmenu.addItem(mItem)
            }
            quickParent.submenu = quickSubmenu
            menu.addItem(quickParent)
        }

        let newDefaultParent = NSMenuItem(title: l10n.newItemsDefaultTitle, action: nil, keyEquivalent: "")
        let newDefaultSubmenu = NSMenu()
        let currentNewDefault = newItemsDefaultSectionProvider?() ?? .alwaysShown
        let topBarChoice = NSMenuItem(title: l10n.newItemsPlaceOnMenuBar, action: #selector(menuSetNewItemsAlwaysShown), keyEquivalent: "")
        topBarChoice.target = self
        topBarChoice.state = (currentNewDefault == .alwaysShown) ? .on : .off
        newDefaultSubmenu.addItem(topBarChoice)
        let autoHideChoice = NSMenuItem(title: l10n.newItemsAutoHideToDouhua, action: #selector(menuSetNewItemsHidden), keyEquivalent: "")
        autoHideChoice.target = self
        autoHideChoice.state = (currentNewDefault == .hidden) ? .on : .off
        newDefaultSubmenu.addItem(autoHideChoice)
        newDefaultParent.submenu = newDefaultSubmenu
        menu.addItem(newDefaultParent)

        let engineParent = NSMenuItem(title: l10n.menuHidingEngineSubmenu, action: nil, keyEquivalent: "")
        let engineSubmenu = NSMenu()
        let currentEngine = hidingEngineProvider?() ?? .assessmentMode
        let ccChoice = NSMenuItem(title: l10n.hidingEngineControlCenterOption, action: #selector(menuUseControlCenterHidingEngine), keyEquivalent: "")
        ccChoice.target = self
        ccChoice.state = (currentEngine == .controlCenterNative) ? .on : .off
        engineSubmenu.addItem(ccChoice)
        let assessmentChoice = NSMenuItem(title: l10n.hidingEngineAssessmentOption, action: #selector(menuUseAssessmentHidingEngine), keyEquivalent: "")
        assessmentChoice.target = self
        assessmentChoice.state = (currentEngine == .assessmentMode) ? .on : .off
        engineSubmenu.addItem(assessmentChoice)
        let classicChoice = NSMenuItem(title: l10n.hidingEngineClassicOption, action: #selector(menuUseClassicHidingEngine), keyEquivalent: "")
        classicChoice.target = self
        classicChoice.state = (currentEngine == .classicSpacer) ? .on : .off
        engineSubmenu.addItem(classicChoice)
        engineParent.submenu = engineSubmenu
        menu.addItem(engineParent)

        menu.addItem(.separator())

        let profileParent = NSMenuItem(title: l10n.menuSwitchProfile, action: nil, keyEquivalent: "")
        let profileSubmenu = NSMenu()
        for profile in availableProfiles {
            let pItem = NSMenuItem(title: profile.name, action: #selector(menuSelectProfile(_:)), keyEquivalent: "")
            pItem.target = self
            pItem.representedObject = profile.id
            pItem.state = profile.id == activeProfileId ? .on : .off
            profileSubmenu.addItem(pItem)
        }
        profileParent.submenu = profileSubmenu
        menu.addItem(profileParent)

        let langParent = NSMenuItem(title: l10n.menuSwitchLanguage, action: nil, keyEquivalent: "")
        let langSubmenu = NSMenu()
        for lang in AppLanguage.allCases {
            let lItem = NSMenuItem(title: lang.nativeDisplayName, action: #selector(menuSelectLanguage(_:)), keyEquivalent: "")
            lItem.target = self
            lItem.representedObject = lang.rawValue
            lItem.state = lang == currentLanguage ? .on : .off
            langSubmenu.addItem(lItem)
        }
        langParent.submenu = langSubmenu
        menu.addItem(langParent)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: l10n.menuOpenSettings, action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let permHUDItem = NSMenuItem(title: l10n.menuOpenPermissionHUD, action: #selector(menuOpenPermissionHUD), keyEquivalent: "")
        permHUDItem.target = self
        menu.addItem(permHUDItem)

        let resetItem = NSMenuItem(title: l10n.menuResetMenuBar, action: #selector(menuResetMenuBar), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        let quitItem = NSMenuItem(title: l10n.menuQuit, action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        if let anchorButton, anchorButton.window != nil {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchorButton)
        } else if let mainItem = mainToggleItem, mainItem.isVisible, let button = mainItem.button {
            mainItem.menu = menu
            button.performClick(nil)
            mainItem.menu = nil
        } else {
            let candidates: [NSStatusItem?] = [hiddenDividerItem, alwaysHiddenDividerItem] + spacerItems.values.map(Optional.some)
            if let fallbackButton = candidates.compactMap({ $0 }).first(where: { $0.isVisible && $0.button?.window != nil })?.button {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: fallbackButton)
            } else {
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            }
        }
    }

    @objc private func handleFocusMirrorClicked(_ sender: Any?) { onFocusMirrorClick?() }
    @objc private func menuToggleHidden() { onToggleHiddenInline?() }
    @objc private func menuOpenFloatingBar() { onOpenFloatingBar?() }
    @objc private func menuOpenCommandBar() { onOpenCommandBar?() }
    @objc private func menuToggleFocusMode() { onToggleFocusMode?() }
    @objc private func menuToggleAllOrganize() { onMainToggleLeftClick?(true) }
    @objc private func menuToggleQuickItem(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? MenuBarItemSnapshot {
            onQuickToggleItem?(item)
        }
    }
    @objc private func menuSetNewItemsAlwaysShown() { onSetNewItemsDefaultSection?(.alwaysShown) }
    @objc private func menuSetNewItemsHidden() { onSetNewItemsDefaultSection?(.hidden) }
    @objc private func menuUseControlCenterHidingEngine() { onSelectHidingEngine?(.controlCenterNative) }
    @objc private func menuUseAssessmentHidingEngine() { onSelectHidingEngine?(.assessmentMode) }
    @objc private func menuUseClassicHidingEngine() { onSelectHidingEngine?(.classicSpacer) }
    @objc private func menuSelectProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { onSwitchProfile?(id) }
    }
    @objc private func menuSelectLanguage(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let lang = AppLanguage(rawValue: raw) {
            onSelectLanguage?(lang)
        }
    }
    @objc private func menuOpenSettings() { onOpenSettings?() }
    @objc private func menuOpenPermissionHUD() { onOpenPermissionHUD?() }
    @objc private func menuResetMenuBar() { onResetMenuBar?() }
    @objc private func menuQuit() { onQuitRequested?() }
}
