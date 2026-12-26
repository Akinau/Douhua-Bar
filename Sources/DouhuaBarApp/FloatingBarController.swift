import AppKit
import Observation
import SwiftUI
import DouhuaBarCore

final class FloatingGlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    @objc var _hasActiveAppearance: Bool { true }
}

private final class FloatingBarHostingView: NSHostingView<FloatingBarContentView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
@Observable
private final class FloatingBarUIState {
    var includeAlwaysHidden: Bool = false
    var selectedGroupID: UUID? = nil
    var isSubBarPopupMode: Bool = false
}

/// Sleek horizontal macOS 27 Liquid Glass menu-bar-style floating strip (Ice Bar / Bartender Bar style)
/// displaying authentic status bar glyphs right below the top menu bar with zero-lag instant opening.
@MainActor
final class FloatingBarController {
    private var panel: FloatingGlassPanel?
    private var hostingView: NSHostingView<FloatingBarContentView>?
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var appSwitchObserver: NSObjectProtocol?
    nonisolated(unsafe) private var screenParamsObserver: NSObjectProtocol?
    private weak var appState: AppState?
    private let uiState = FloatingBarUIState()

    private var appliedTheme: FloatingBarTheme?
    private var appliedTintHex: String?
    private var appliedCornerRadius: Double?
    private var appliedIconSize: Double?
    private var appliedMenuBarDark: Bool?
    private var visibilityGeneration: UInt64 = 0

    init(appState: AppState) {
        self.appState = appState
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible, let appState = self.appState else {
                    return
                }
                self.positionPanel(panel, appState: appState, animated: false)
            }
        }
    }

    deinit {
        if let screenParamsObserver {
            NotificationCenter.default.removeObserver(screenParamsObserver)
        }
    }

    var isPointerInside: Bool {
        guard let panel, panel.isVisible else { return false }
        return NSMouseInRect(NSEvent.mouseLocation, panel.frame, false)
    }

    func show() {
        guard let appState else { return }
        visibilityGeneration &+= 1
        let wasAlreadyVisible = (panel?.isVisible == true)
        if let pendingGroup = appState.pendingFloatingBarGroupFilterID {
            uiState.selectedGroupID = pendingGroup
            uiState.isSubBarPopupMode = appState.pendingFloatingBarOpenedFromSubBar
            appState.pendingFloatingBarGroupFilterID = nil
            appState.pendingFloatingBarOpenedFromSubBar = false
        } else {
            appState.pendingFloatingBarAnchorRect = nil
            appState.activePinnedSubBarGroupID = nil
            if uiState.isSubBarPopupMode {
                uiState.selectedGroupID = nil
                uiState.isSubBarPopupMode = false
            } else if let gid = uiState.selectedGroupID,
                      !appState.settings.activeProfile.groups.contains(where: { $0.id == gid }) {
                uiState.selectedGroupID = nil
            }
        }

        if panel == nil {
            createPanel(appState: appState)
        } else {
            refreshGlassContainerIfThemeChanged(appState: appState)
        }

        guard let panel else { return }
        if wasAlreadyVisible {
            positionPanel(panel, appState: appState, animated: true)
            panel.orderFrontRegardless()
            installDismissMonitors()
            return
        }
        positionPanel(panel, appState: appState, animated: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        installDismissMonitors()
    }

    func hide(immediate: Bool = false) {
        visibilityGeneration &+= 1
        let expectedGen = visibilityGeneration
        removeDismissMonitors()
        appState?.pendingFloatingBarAnchorRect = nil
        appState?.activePinnedSubBarGroupID = nil
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
        guard let panel, panel.isVisible else { return }
        if immediate {
            panel.orderOut(nil)
            panel.alphaValue = 1
            AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel.contentView)
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, self.visibilityGeneration == expectedGen, self.appState?.isFloatingBarVisible == false else {
                    return
                }
                panel?.orderOut(nil)
                panel?.alphaValue = 1
                AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
            }
        })
    }

    private func effectiveCornerRadius(appState: AppState) -> CGFloat {
        let h = barHeight(appState: appState)
        return min(CGFloat(appState.settings.floatingBarCornerRadius), h * 0.5)
    }

    private func barHeight(appState: AppState) -> CGFloat {
        CGFloat(max(36.0, min(46.0, appState.settings.floatingBarIconSize + 10.0)))
    }

    private func createPanel(appState: AppState) {
        let h = barHeight(appState: appState)
        let p = FloatingGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: h),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        p.level = .statusBar
        p.isFloatingPanel = true
        p.hasShadow = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.tabbingMode = .disallowed
        p.isRestorable = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let rootView = FloatingBarContentView(
            appState: appState,
            uiState: uiState,
            onLayoutNeeded: { [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                self.positionPanel(panel, appState: appState, animated: true)
            },
            onDismiss: { [weak self] in
                appState.isFloatingBarVisible = false
                appState.systemMonitor.recordManualDismiss()
                self?.hide()
            }
        )
        let hosting = FloatingBarHostingView(rootView: rootView)
        hosting.sizingOptions = []
        self.hostingView = hosting
        self.panel = p
        applyGlassContainer(panel: p, hosting: hosting, appState: appState)
    }

    func syncAppearanceIfNeeded() {
        guard let appState else { return }
        refreshGlassContainerIfThemeChanged(appState: appState)
        let iconSizeChanged = (appliedIconSize != appState.settings.floatingBarIconSize)
        appliedIconSize = appState.settings.floatingBarIconSize
        if let panel, panel.isVisible || iconSizeChanged {
            if panel.isVisible {
                positionPanel(panel, appState: appState, animated: false)
            }
        }
    }

    private func resolvedAppearance(for appState: AppState) -> (nsAppearance: NSAppearance?, isDark: Bool) {
        let menuBarDark = appState.separatorEngine.currentMenuBarIsDark()
        if appState.isMenuBarDark != menuBarDark {
            appState.isMenuBarDark = menuBarDark
        }
        switch appState.settings.floatingBarTheme {
        case .frostedDark:
            return (NSAppearance(named: .darkAqua), true)
        case .frostedLight:
            return (NSAppearance(named: .aqua), false)
        case .liquidGlassRegular, .liquidGlassClear, .tintedAccent:
            return (NSAppearance(named: menuBarDark ? .darkAqua : .aqua), menuBarDark)
        }
    }

    private func refreshGlassContainerIfThemeChanged(appState: AppState) {
        guard let panel, let hosting = hostingView else { return }
        let s = appState.settings
        let desiredRadius = Double(effectiveCornerRadius(appState: appState))
        let resolved = resolvedAppearance(for: appState)
        guard appliedTheme != s.floatingBarTheme
                || appliedTintHex != s.floatingBarTintHex
                || appliedCornerRadius != desiredRadius
                || appliedMenuBarDark != resolved.isDark else {
            return
        }
        applyGlassContainer(panel: panel, hosting: hosting, appState: appState)
    }

    private func applyGlassContainer(
        panel: NSPanel,
        hosting: NSHostingView<FloatingBarContentView>,
        appState: AppState
    ) {
        let s = appState.settings
        let radius = effectiveCornerRadius(appState: appState)
        let resolved = resolvedAppearance(for: appState)
        panel.appearance = resolved.nsAppearance
        if let existing = panel.contentView,
           hosting.isDescendant(of: existing),
           LiquidGlassContainerFactory.updateBackgroundViewIfPossible(
               existing,
               theme: s.floatingBarTheme,
               tintHex: s.floatingBarTintHex,
               cornerRadius: radius,
               appearance: resolved.nsAppearance
           ) {
            appliedTheme = s.floatingBarTheme
            appliedTintHex = s.floatingBarTintHex
            appliedCornerRadius = Double(radius)
            appliedIconSize = s.floatingBarIconSize
            appliedMenuBarDark = resolved.isDark
            return
        }
        hosting.removeFromSuperview()
        let container = LiquidGlassContainerFactory.makeBackgroundView(
            theme: s.floatingBarTheme,
            tintHex: s.floatingBarTintHex,
            cornerRadius: radius,
            appearance: resolved.nsAppearance,
            contentView: hosting
        )
        panel.contentView = container
        appliedTheme = s.floatingBarTheme
        appliedTintHex = s.floatingBarTintHex
        appliedCornerRadius = Double(radius)
        appliedIconSize = s.floatingBarIconSize
        appliedMenuBarDark = resolved.isDark
    }

    private func positionPanel(_ panel: NSPanel, appState: AppState, animated: Bool) {
        let rawAnchor = appState.pendingFloatingBarAnchorRect ?? appState.separatorEngine.mainToggleItem?.button?.window?.frame
        let anchorScreen = rawAnchor.flatMap { ScreenMenuBarBounds.appKitScreen(forAppKitRect: $0) }
        let anchorFrame: CGRect? = {
            if let pinnedAnchor = appState.pendingFloatingBarAnchorRect, pinnedAnchor.width >= 2 {
                return pinnedAnchor
            }
            guard !appState.settings.hideMainStatusIcon,
                  let rawAnchor,
                  let anchorScreen,
                  rawAnchor.width >= 2,
                  rawAnchor.maxX >= anchorScreen.frame.minX + 40 else {
                return nil
            }
            return rawAnchor
        }()
        let targetScreen = anchorScreen ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }

        let primaryItems = appState.currentlyHiddenBarItems(includeAlwaysHidden: uiState.includeAlwaysHidden)
        let baseItems = (primaryItems.isEmpty && !uiState.includeAlwaysHidden)
            ? appState.currentlyHiddenBarItems(includeAlwaysHidden: true).filter { $0.section == .alwaysHidden }
            : primaryItems
        let activeGroups = appState.settings.activeProfile.groups
        let items: [MenuBarItemSnapshot]
        if let gid = uiState.selectedGroupID,
           let group = activeGroups.first(where: { $0.id == gid }) {
            let idSet = Set(group.canonicalIDs)
            items = appState.settings.activeProfile.sortItems(baseItems.filter { idSet.contains($0.key.canonicalID) })
        } else {
            items = appState.settings.activeProfile.sortItems(baseItems)
        }

        let height = Double(barHeight(appState: appState))
        let targetGlyphHeight = FloatingBarLayoutMetrics.glyphHeight(iconSize: appState.settings.floatingBarIconSize)

        let slotWidths: [Double] = items.map { item in
            let snap = appState.liveSnapshotIfAvailable(for: item)
            return FloatingBarLayoutMetrics.slotWidth(
                snapshotWidth: snap.map { Double($0.size.width) },
                snapshotHeight: snap.map { Double($0.size.height) },
                glyphHeight: targetGlyphHeight
            )
        }
        let groupStripExtra = (activeGroups.isEmpty || uiState.isSubBarPopupMode) ? 0.0 : min(220.0, Double(activeGroups.count + 1) * 46.0 + 18.0)
        let computedWidth = min(
            Double(screen.visibleFrame.width) - 24.0,
            FloatingBarLayoutMetrics.panelWidth(
                slotWidths: slotWidths,
                utilityButtonCount: 5,
                screenVisibleWidth: Double(screen.visibleFrame.width)
            ) + groupStripExtra
        )

        let menuBarBottom = screen.frame.maxY - max(26.0, NSStatusBar.system.thickness + 4.0)
        let desiredRight = (anchorFrame?.maxX ?? (screen.visibleFrame.maxX - 16.0)) + 28.0
        let rawX = desiredRight - computedWidth
        let clampedX = max(screen.visibleFrame.minX + 12.0, min(rawX, screen.visibleFrame.maxX - computedWidth - 12.0))
        let y = menuBarBottom - height - 5.0
        let targetFrame = NSRect(x: clampedX, y: y, width: computedWidth, height: height)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let mouse = NSEvent.mouseLocation
                if !NSMouseInRect(mouse, panel.frame, false) {
                    if self.appState?.separatorEngine.isPointInOwnTriggerButton(mouse) == true {
                        return
                    }
                    self.dismissCleanly()
                }
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if event.window !== panel {
                let mouse = NSEvent.mouseLocation
                if self.appState?.separatorEngine.isPointInOwnTriggerButton(mouse) == true {
                    return event
                }
                self.dismissCleanly()
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if let keyWin = NSApp.keyWindow, keyWin !== panel {
                return event
            }
            if let evWin = event.window, evWin !== panel {
                return event
            }
            if event.keyCode == 53 {
                self.dismissCleanly()
                return nil
            }
            return event
        }
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let mouse = NSEvent.mouseLocation
                if !NSMouseInRect(mouse, panel.frame, false) {
                    self.dismissCleanly()
                }
            }
        }
    }

    private func dismissCleanly() {
        appState?.isFloatingBarVisible = false
        appState?.activePinnedSubBarGroupID = nil
        appState?.systemMonitor.recordManualDismiss()
        hide()
    }

    private func removeDismissMonitors() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
            self.appSwitchObserver = nil
        }
    }
}

private struct FloatingBarLayoutSignature: Equatable {
    let itemIDs: [String]
    let glyphWidths: [Int]
    let iconSizeBucket: Int
    let groupIDs: [UUID]
}

private struct FloatingBarContentView: View {
    var appState: AppState
    @Bindable var uiState: FloatingBarUIState
    var onLayoutNeeded: () -> Void
    var onDismiss: () -> Void

    @State private var hoveredID: String?

    private var displayedItems: [MenuBarItemSnapshot] {
        let filtered = appState.currentlyHiddenBarItems(includeAlwaysHidden: uiState.includeAlwaysHidden)
        let base = (filtered.isEmpty && !uiState.includeAlwaysHidden)
            ? appState.currentlyHiddenBarItems(includeAlwaysHidden: true).filter { $0.section == .alwaysHidden }
            : filtered
        let groupFiltered: [MenuBarItemSnapshot]
        if let gid = uiState.selectedGroupID,
           let group = appState.settings.activeProfile.groups.first(where: { $0.id == gid }) {
            let idSet = Set(group.canonicalIDs)
            groupFiltered = base.filter { idSet.contains($0.key.canonicalID) }
        } else {
            groupFiltered = base
        }
        return appState.settings.activeProfile.sortItems(groupFiltered)
    }

    var body: some View {
        let _ = appState.snapshotRevision
        let l10n = appState.l10n
        let groups = appState.settings.activeProfile.groups
        let items = displayedItems
        let glyphWidthSignature = items.map { item -> Int in
            Int((appState.liveSnapshotIfAvailable(for: item)?.size.width ?? 0).rounded())
        }
        let glyphHeight = FloatingBarLayoutMetrics.glyphHeight(iconSize: appState.settings.floatingBarIconSize)
        let preferDark: Bool = {
            switch appState.settings.floatingBarTheme {
            case .frostedDark: return true
            case .frostedLight: return false
            default: return appState.isMenuBarDark
            }
        }()

        let layoutSignature = FloatingBarLayoutSignature(
            itemIDs: items.map(\.id),
            glyphWidths: glyphWidthSignature,
            iconSizeBucket: Int(appState.settings.floatingBarIconSize.rounded()),
            groupIDs: groups.map(\.id)
        )

        HStack(spacing: 8) {
            if !groups.isEmpty && !uiState.isSubBarPopupMode {
                HStack(spacing: 4) {
                    Button {
                        uiState.selectedGroupID = nil
                        onLayoutNeeded()
                    } label: {
                        Text(l10n.cmdFilterAll)
                            .font(.system(size: 10, weight: uiState.selectedGroupID == nil ? .semibold : .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                uiState.selectedGroupID == nil ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)

                    ForEach(groups) { group in
                        let isSelected = uiState.selectedGroupID == group.id
                        Button {
                            uiState.selectedGroupID = isSelected ? nil : group.id
                            onLayoutNeeded()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: group.iconName)
                                    .font(.system(size: 9.5))
                                Text(group.name)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 0.75, height: 18)
            }

            if items.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(l10n.noHiddenItemsHint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.leading, 4)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(items) { item in
                            let liveSnap = appState.liveSnapshotIfAvailable(for: item)
                            FloatingStatusBarGlyphSlot(
                                item: item,
                                icon: appState.icon(for: item),
                                hasLiveSnapshot: liveSnap != nil,
                                glyphHeight: glyphHeight,
                                preferDark: preferDark,
                                isHovered: hoveredID == item.id
                            )
                            .overlay {
                                FloatingBarTileInteractionOverlay(
                                    item: item,
                                    l10n: l10n,
                                    onHoverChanged: { inside in
                                        hoveredID = inside ? item.id : (hoveredID == item.id ? nil : hoveredID)
                                    },
                                    onActivate: { clickKind, modifierFlags in
                                        appState.activateItem(item, clickKind: clickKind, modifierFlags: modifierFlags)
                                    },
                                    onMoveToSection: { targetSection in
                                        appState.moveItem(item, to: targetSection)
                                    }
                                )
                            }
                            .dropDestination(for: String.self) { droppedIDs, _ in
                                guard let draggedID = droppedIDs.first else { return false }
                                appState.moveItemDirectOrder(draggedID: draggedID, ontoTargetID: item.key.canonicalID)
                                return true
                            }
                        }
                    }
                    .padding(.horizontal, 3)
                    .padding(.vertical, 3)
                }
            }

            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 0.75, height: 18)

            // Compact native circular glass utility icons on the trailing edge of the status bar strip
            // (avoiding AppKit `.help` tooltips on non-activating panels to prevent stuck layer-103 windows).
            DouhuaGlassContainer(spacing: 4) {
                HStack(spacing: 4) {
                    FloatingQuickHideMenuButton(appState: appState)
                        .frame(width: 22, height: 22)
                        .douhuaGlassCircle(clear: true, interactive: true)

                    Button {
                        uiState.includeAlwaysHidden.toggle()
                        onLayoutNeeded()
                    } label: {
                        Image(systemName: uiState.includeAlwaysHidden ? "archivebox.fill" : "archivebox")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(uiState.includeAlwaysHidden ? Color.accentColor : Color.primary.opacity(0.82))
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .douhuaGlassCircle(
                        clear: !uiState.includeAlwaysHidden,
                        interactive: true,
                        tint: uiState.includeAlwaysHidden ? Color.accentColor.opacity(0.22) : nil
                    )

                    Button {
                        onDismiss()
                        appState.onRequestToggleCommandBar?()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.84))
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .douhuaGlassCircle(clear: true, interactive: true)

                    Button {
                        onDismiss()
                        appState.onRequestOpenSettings?()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.84))
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .douhuaGlassCircle(clear: true, interactive: true)

                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .douhuaGlassCircle(clear: true, interactive: true)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .applyFloatingBarSurfaceModifiers(preferDark: preferDark)
        .onChange(of: layoutSignature) { _, newSig in
            if let gid = uiState.selectedGroupID, !newSig.groupIDs.contains(gid) {
                uiState.selectedGroupID = nil
            }
            onLayoutNeeded()
        }
    }
}

private extension View {
    func applyFloatingBarSurfaceModifiers(preferDark: Bool) -> some View {
        modifier(FloatingBarSurfaceModifier(preferDark: preferDark))
    }
}

private struct FloatingBarSurfaceModifier: ViewModifier {
    let preferDark: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .materialActiveAppearance(.active)
                .environment(\.colorScheme, preferDark ? .dark : .light)
        } else {
            content
                .environment(\.colorScheme, preferDark ? .dark : .light)
        }
    }
}

/// Renders a single menu bar item inside the horizontal Douhua Bar strip in authentic macOS menu-bar proportions
/// (real status bar glyph at natural aspect ratio, crisp hover highlight, zero clunky launcher card chrome).
private struct FloatingStatusBarGlyphSlot: View {
    let item: MenuBarItemSnapshot
    let icon: NSImage
    let hasLiveSnapshot: Bool
    let glyphHeight: Double
    let preferDark: Bool
    let isHovered: Bool

    private var slotWidth: CGFloat {
        CGFloat(
            FloatingBarLayoutMetrics.slotWidth(
                snapshotWidth: hasLiveSnapshot ? Double(icon.size.width) : nil,
                snapshotHeight: hasLiveSnapshot ? Double(icon.size.height) : nil,
                glyphHeight: glyphHeight
            )
        )
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.14) : Color.clear)

            Image(nsImage: icon)
                .renderingMode(icon.isTemplate ? .template : .original)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(preferDark ? Color.white.opacity(0.95) : Color.black.opacity(0.88))
                .frame(
                    maxWidth: hasLiveSnapshot ? slotWidth - 6.0 : glyphHeight,
                    maxHeight: glyphHeight
                )
        }
        .frame(width: slotWidth, height: glyphHeight + 10.0)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.easeOut(duration: 0.10), value: isHovered)
    }
}

/// AppKit event bridge preventing SwiftUI `.draggable` from swallowing single clicks on Floating Bar slots.
private struct FloatingBarTileInteractionOverlay: NSViewRepresentable {
    let item: MenuBarItemSnapshot
    let l10n: L10n
    let onHoverChanged: (Bool) -> Void
    let onActivate: (MenuBarClickKind, NSEvent.ModifierFlags) -> Void
    let onMoveToSection: (MenuBarSection) -> Void

    func makeNSView(context: Context) -> InteractiveTileNSView {
        let view = InteractiveTileNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: InteractiveTileNSView, context: Context) {
        nsView.item = item
        nsView.l10n = l10n
        nsView.onHoverChanged = onHoverChanged
        nsView.onActivate = onActivate
        nsView.onMoveToSection = onMoveToSection
        // Never attach AppKit `nsView.toolTip` on non-activating borderless panels:
        // macOS can strand an `NSToolTipPanel` (`layer=103`) onscreen after `orderOut`.
        nsView.toolTip = nil
    }

    final class InteractiveTileNSView: NSView, NSDraggingSource {
        var item: MenuBarItemSnapshot?
        var l10n: L10n?
        var onHoverChanged: ((Bool) -> Void)?
        var onActivate: ((MenuBarClickKind, NSEvent.ModifierFlags) -> Void)?
        var onMoveToSection: ((MenuBarSection) -> Void)?

        private var mouseDownLocation: NSPoint?
        private var mouseDownScreenLocation: NSPoint?
        private var mouseDownDate: Date?
        private var rightMouseDownDate: Date?
        private var rightMouseDownScreenLocation: NSPoint?
        private var didStartDrag = false
        private var trackingArea: NSTrackingArea?

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
            let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            onHoverChanged?(true)
        }

        override func mouseExited(with event: NSEvent) {
            onHoverChanged?(false)
        }

        override func mouseDown(with event: NSEvent) {
            mouseDownLocation = convert(event.locationInWindow, from: nil)
            mouseDownScreenLocation = NSEvent.mouseLocation
            mouseDownDate = Date()
            didStartDrag = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard !didStartDrag, let start = mouseDownLocation, let item else { return }
            let current = convert(event.locationInWindow, from: nil)
            let dist = hypot(current.x - start.x, current.y - start.y)
            guard dist >= 7.0 else { return }

            didStartDrag = true
            let dragItem = NSDraggingItem(pasteboardWriter: NSString(string: item.key.canonicalID))
            dragItem.setDraggingFrame(bounds, contents: nil)
            beginDraggingSession(with: [dragItem], event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            let downScreen = mouseDownScreenLocation
            let downDate = mouseDownDate
            defer {
                mouseDownLocation = nil
                mouseDownScreenLocation = nil
                mouseDownDate = nil
                didStartDrag = false
            }
            guard !didStartDrag else { return }
            if let downDate, Date().timeIntervalSince(downDate) > 0.85 { return }
            if let downScreen {
                let upScreen = NSEvent.mouseLocation
                if hypot(upScreen.x - downScreen.x, upScreen.y - downScreen.y) >= 10.0 { return }
            }
            onHoverChanged?(false)
            onActivate?(.left, event.modifierFlags)
        }

        override func rightMouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command) {
                super.rightMouseDown(with: event)
                return
            }
            rightMouseDownDate = Date()
            rightMouseDownScreenLocation = NSEvent.mouseLocation
        }

        override func rightMouseUp(with event: NSEvent) {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command) {
                super.rightMouseUp(with: event)
                return
            }
            let downDate = rightMouseDownDate
            let downScreen = rightMouseDownScreenLocation
            defer {
                rightMouseDownDate = nil
                rightMouseDownScreenLocation = nil
            }
            guard let downDate, Date().timeIntervalSince(downDate) <= 0.85 else { return }
            if let downScreen {
                let upScreen = NSEvent.mouseLocation
                if hypot(upScreen.x - downScreen.x, upScreen.y - downScreen.y) >= 10.0 {
                    return
                }
            }
            onHoverChanged?(false)
            onActivate?(.right, event.modifierFlags)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command) else {
                return nil
            }
            guard let item, let l10n else { return nil }
            let menu = NSMenu()
            menu.autoenablesItems = false
            let triggerItem = NSMenuItem(title: l10n.triggerMenuAction, action: #selector(handleTriggerMenu(_:)), keyEquivalent: "")
            triggerItem.target = self
            menu.addItem(triggerItem)
            let rightTriggerItem = NSMenuItem(title: l10n.triggerRightClickAction, action: #selector(handleTriggerRightClick(_:)), keyEquivalent: "")
            rightTriggerItem.target = self
            menu.addItem(rightTriggerItem)
            menu.addItem(.separator())

            for sec in MenuBarSection.allCases {
                let moveItem = NSMenuItem(title: l10n.moveToSection(sec), action: #selector(handleMoveSection(_:)), keyEquivalent: "")
                moveItem.target = self
                moveItem.representedObject = sec.rawValue
                moveItem.isEnabled = (item.section != sec)
                menu.addItem(moveItem)
            }
            return menu
        }

        @objc private func handleTriggerMenu(_ sender: NSMenuItem) {
            onActivate?(.left, [])
        }

        @objc private func handleTriggerRightClick(_ sender: NSMenuItem) {
            onActivate?(.right, [])
        }

        @objc private func handleMoveSection(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String,
                  let section = MenuBarSection(rawValue: raw) else { return }
            onMoveToSection?(section)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .move
        }
    }
}

/// Non-activating circular button opening a native NSMenu right below the Floating Bar
/// to hide any currently shown top-bar app or toggle new-app default placement in 1 click.
private struct FloatingQuickHideMenuButton: NSViewRepresentable {
    var appState: AppState

    func makeNSView(context: Context) -> QuickHideButtonNSView {
        let view = QuickHideButtonNSView()
        view.appState = appState
        return view
    }

    func updateNSView(_ nsView: QuickHideButtonNSView, context: Context) {
        nsView.appState = appState
    }

    final class QuickHideButtonNSView: NSView {
        var appState: AppState?
        private var isHovered = false
        private var trackingArea: NSTrackingArea?
        private let imageView = NSImageView()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            let img = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: "Quick Hide")?.withSymbolConfiguration(config)
            img?.isTemplate = true
            imageView.image = img
            imageView.contentTintColor = .labelColor.withAlphaComponent(0.84)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
            imageView.contentTintColor = .controlAccentColor
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
            imageView.contentTintColor = .labelColor.withAlphaComponent(0.84)
        }

        override func mouseDown(with event: NSEvent) {
            guard let appState else { return }
            let l10n = appState.l10n
            let menu = NSMenu()
            menu.autoenablesItems = false

            let header = NSMenuItem(title: l10n.quickHideMenuHeader, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            let shown = appState.currentlyVisibleThirdPartyShownItems
            if shown.isEmpty {
                let empty = NSMenuItem(title: l10n.quickHideEmptyShown, action: nil, keyEquivalent: "")
                empty.isEnabled = false
                menu.addItem(empty)
            } else {
                for item in shown {
                    let mItem = NSMenuItem(title: item.displayName, action: #selector(handleHideItem(_:)), keyEquivalent: "")
                    mItem.target = self
                    mItem.representedObject = item
                    let img = appState.icon(for: item)
                    let iconCopy = (img.copy() as? NSImage) ?? img
                    let h: CGFloat = 16.0
                    let w: CGFloat = iconCopy.size.height > 1
                        ? min(36.0, max(16.0, h * (iconCopy.size.width / iconCopy.size.height)))
                        : 16.0
                    iconCopy.size = NSSize(width: w, height: h)
                    mItem.image = iconCopy
                    menu.addItem(mItem)
                }
            }

            menu.addItem(.separator())

            let defaultHeader = NSMenuItem(title: l10n.newItemsDefaultTitle, action: nil, keyEquivalent: "")
            defaultHeader.isEnabled = false
            menu.addItem(defaultHeader)

            let currentDefault = appState.settings.newItemsDefaultSection
            let topBarOption = NSMenuItem(title: l10n.newItemsPlaceOnMenuBar, action: #selector(handleSetNewShown), keyEquivalent: "")
            topBarOption.target = self
            topBarOption.state = (currentDefault == .alwaysShown) ? .on : .off
            menu.addItem(topBarOption)

            let autoHideOption = NSMenuItem(title: l10n.newItemsAutoHideToDouhua, action: #selector(handleSetNewHidden), keyEquivalent: "")
            autoHideOption.target = self
            autoHideOption.state = (currentDefault == .hidden) ? .on : .off
            menu.addItem(autoHideOption)

            menu.addItem(.separator())
            let tip = NSMenuItem(title: l10n.optionRightClickHint, action: nil, keyEquivalent: "")
            tip.isEnabled = false
            menu.addItem(tip)

            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
        }

        @objc private func handleHideItem(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? MenuBarItemSnapshot else { return }
            appState?.moveItem(item, to: .hidden)
        }

        @objc private func handleSetNewShown() {
            appState?.setNewItemsDefaultSection(.alwaysShown)
        }

        @objc private func handleSetNewHidden() {
            appState?.setNewItemsDefaultSection(.hidden)
        }
    }
}
