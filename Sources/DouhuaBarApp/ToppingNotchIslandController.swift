import AppKit
import Observation
import SwiftUI
import DouhuaBarCore

@MainActor
@Observable
private final class ToppingIslandUIState {
    var isExpanded: Bool = false
    var liveBanner: AgentStatusEntry?
    var isHovering: Bool = false
}

/// Optional native macOS 27 Liquid Glass dynamic notch/top island for active Douhua Toppings.
/// Strictly allocates 0 windows/panels/observers when no toppings are enabled.
/// Uses a single persistent NSHostingView inside NSGlassEffectView for stutter-free 120fps transitions.
@MainActor
final class ToppingNotchIslandController {
    private var panel: NSPanel?
    private weak var appState: AppState?
    private let uiState = ToppingIslandUIState()
    private var outsideGlobalMonitor: Any?
    private var outsideLocalMonitor: Any?
    private var bannerDismissTask: Task<Void, Never>?
    private var delayedRefreshTask: Task<Void, Never>?
    private var appliedTheme: FloatingBarTheme?
    private var appliedTintHex: String?
    nonisolated(unsafe) private var screenParamsObserver: NSObjectProtocol?

    init(appState: AppState) {
        self.appState = appState
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel != nil else { return }
                self.layoutPanel(animated: false)
            }
        }
    }

    deinit {
        if let screenParamsObserver {
            NotificationCenter.default.removeObserver(screenParamsObserver)
        }
    }

    func sync() {
        guard let appState,
              !appState.settings.enabledToppings.isEmpty,
              (appState.settings.showNotchIsland || uiState.liveBanner != nil) else {
            destroy()
            return
        }

        if panel == nil {
            createPanel(appState: appState)
            layoutPanel(animated: false)
            panel?.orderFrontRegardless()
        } else {
            refreshGlassSurfaceIfNeeded(appState: appState)
            if panel?.isVisible != true {
                layoutPanel(animated: false)
                panel?.orderFrontRegardless()
            }
        }
    }

    private func refreshGlassSurfaceIfNeeded(appState: AppState) {
        guard let contentView = panel?.contentView else { return }
        let theme = appState.settings.floatingBarTheme
        let tintHex = appState.settings.floatingBarTintHex
        guard appliedTheme != theme || appliedTintHex != tintHex else { return }
        let targetRadius: CGFloat = uiState.isExpanded ? 22 : (uiState.liveBanner != nil ? 20 : 15)
        if LiquidGlassContainerFactory.updateBackgroundViewIfPossible(
            contentView,
            theme: theme,
            tintHex: tintHex,
            cornerRadius: targetRadius
        ) {
            appliedTheme = theme
            appliedTintHex = tintHex
        }
    }

    func destroy() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        delayedRefreshTask?.cancel()
        delayedRefreshTask = nil
        appState?.toppingsService.setToppingsUIVisible(false, source: "notchIsland")
        removeOutsideMonitors()
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
        panel?.orderOut(nil)
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
        panel?.contentView = nil
        panel = nil
        appliedTheme = nil
        appliedTintHex = nil
        uiState.isExpanded = false
        uiState.liveBanner = nil
    }

    func presentLiveNotification(_ entry: AgentStatusEntry) {
        guard let appState,
              !appState.settings.enabledToppings.isEmpty else {
            return
        }
        uiState.liveBanner = entry
        sync()
        if !uiState.isExpanded {
            layoutPanel(animated: true)
        }
        panel?.orderFrontRegardless()
        appState.playToppingNotificationSound()

        bannerDismissTask?.cancel()
        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5.0))
            guard !Task.isCancelled, let self else { return }
            if self.uiState.isHovering {
                try? await Task.sleep(for: .seconds(3.0))
            }
            guard !Task.isCancelled else { return }
            if self.uiState.liveBanner?.id == entry.id {
                self.uiState.liveBanner = nil
                if let appState = self.appState, !appState.settings.showNotchIsland, !self.uiState.isExpanded {
                    self.destroy()
                } else if !self.uiState.isExpanded {
                    self.layoutPanel(animated: true)
                }
            }
        }
    }

    func dismissLiveBanner(matchingID id: String? = nil) {
        guard let current = uiState.liveBanner else { return }
        if let id, current.id != id { return }
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        uiState.liveBanner = nil
        if let appState, !appState.settings.showNotchIsland, !uiState.isExpanded {
            destroy()
        } else if !uiState.isExpanded {
            layoutPanel(animated: true)
        }
    }

    func setExpanded(_ expanded: Bool) {
        guard uiState.isExpanded != expanded, let appState else { return }
        uiState.isExpanded = expanded
        appState.toppingsService.setToppingsUIVisible(expanded, source: "notchIsland")
        if expanded {
            installOutsideMonitors()
            // Defer lsof/process scan until after the 180ms expansion animation completes to keep UI stutter-free.
            delayedRefreshTask?.cancel()
            delayedRefreshTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                if appState.settings.enabledToppings.contains(.aiAgentHub) {
                    appState.toppingsService.refreshDevPorts(force: false)
                }
            }
        } else {
            delayedRefreshTask?.cancel()
            removeOutsideMonitors()
            AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
            if !appState.settings.showNotchIsland, uiState.liveBanner == nil {
                destroy()
                return
            }
        }
        layoutPanel(animated: true)
    }

    private func installOutsideMonitors() {
        removeOutsideMonitors()
        outsideGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.uiState.isExpanded, let panel = self.panel else { return }
                if !NSMouseInRect(NSEvent.mouseLocation, panel.frame, false) {
                    self.setExpanded(false)
                }
            }
        }
        outsideLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.uiState.isExpanded, let panel = self.panel else { return event }
            if event.window !== panel {
                self.setExpanded(false)
            }
            return event
        }
    }

    private func removeOutsideMonitors() {
        if let outsideGlobalMonitor {
            NSEvent.removeMonitor(outsideGlobalMonitor)
            self.outsideGlobalMonitor = nil
        }
        if let outsideLocalMonitor {
            NSEvent.removeMonitor(outsideLocalMonitor)
            self.outsideLocalMonitor = nil
        }
    }

    private func createPanel(appState: AppState) {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 204, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .statusBar
        p.isFloatingPanel = true
        p.isMovableByWindowBackground = false
        p.hasShadow = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.tabbingMode = .disallowed
        p.isRestorable = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let view = ToppingIslandView(
            appState: appState,
            uiState: uiState,
            onToggleExpand: { [weak self] in
                guard let self else { return }
                self.setExpanded(!self.uiState.isExpanded)
            },
            onDismissBanner: { [weak self] in
                guard let self else { return }
                self.bannerDismissTask?.cancel()
                if let id = self.uiState.liveBanner?.id {
                    appState.toppingsService.dismissAgentStatus(id: id)
                }
                self.uiState.liveBanner = nil
                if !appState.settings.showNotchIsland, !self.uiState.isExpanded {
                    self.destroy()
                } else {
                    self.layoutPanel(animated: true)
                }
            },
            onDismissEntry: { [weak self] entryID in
                guard let self else { return }
                appState.toppingsService.dismissAgentStatus(id: entryID)
                if self.uiState.liveBanner?.id == entryID {
                    self.bannerDismissTask?.cancel()
                    self.uiState.liveBanner = nil
                    if !appState.settings.showNotchIsland, !self.uiState.isExpanded {
                        self.destroy()
                    } else if !self.uiState.isExpanded {
                        self.layoutPanel(animated: true)
                    }
                }
            },
            onClearAllNotifications: { [weak self] in
                guard let self else { return }
                self.bannerDismissTask?.cancel()
                self.uiState.liveBanner = nil
                appState.toppingsService.clearAllNotifications()
            }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []

        let theme = appState.settings.floatingBarTheme
        let tintHex = appState.settings.floatingBarTintHex
        let glassContainer = LiquidGlassContainerFactory.makeBackgroundView(
            theme: theme,
            tintHex: tintHex,
            cornerRadius: 15,
            contentView: hosting
        )
        p.contentView = glassContainer
        appliedTheme = theme
        appliedTintHex = tintHex
        self.panel = p
    }

    private func updateGlassCornerRadius(_ radius: CGFloat) {
        guard let contentView = panel?.contentView else { return }
        if #available(macOS 26.0, *), let glass = contentView as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else {
            contentView.layer?.cornerRadius = radius
        }
    }

    private func layoutPanel(animated: Bool) {
        guard let panel,
              let screen = NSScreen.main ?? NSScreen.screens.first else {
            return
        }

        let targetSize: NSSize
        let targetRadius: CGFloat
        if uiState.isExpanded {
            targetSize = NSSize(width: 366, height: 260)
            targetRadius = 22
        } else if uiState.liveBanner != nil {
            targetSize = NSSize(width: 350, height: 56)
            targetRadius = 20
        } else {
            targetSize = NSSize(width: 204, height: 30)
            targetRadius = 15
        }

        updateGlassCornerRadius(targetRadius)

        let notchCenterX: CGFloat = {
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                return (left.maxX + right.minX) * 0.5
            }
            return screen.frame.midX
        }()
        // Sit cleanly below the physical MacBook camera notch and top menu bar on all displays.
        let topAnchorY = min(screen.visibleFrame.maxY, screen.frame.maxY - max(24.0, screen.safeAreaInsets.top)) - 4.0
        let originX = notchCenterX - targetSize.width * 0.5
        let originY = topAnchorY - targetSize.height
        let targetRect = NSRect(origin: NSPoint(x: originX, y: originY), size: targetSize)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetRect, display: true)
            }
        } else {
            panel.setFrame(targetRect, display: true)
        }
    }
}

private struct ToppingIslandView: View {
    var appState: AppState
    var uiState: ToppingIslandUIState
    var onToggleExpand: () -> Void
    var onDismissBanner: () -> Void
    var onDismissEntry: (String) -> Void
    var onClearAllNotifications: () -> Void
    @State private var isDropTargeted = false

    private func accentColor(for state: String?) -> Color {
        switch state {
        case "approval": return .orange
        case "error": return .red
        case "done": return .green
        default: return .cyan
        }
    }

    var body: some View {
        let l10n = appState.l10n
        let agents = appState.toppingsService.agentEntries
        let files = appState.toppingsService.stagedFiles
        let ports = appState.toppingsService.devPorts
        let activeBanner = uiState.liveBanner
        let indicatorColor = activeBanner != nil
            ? accentColor(for: activeBanner?.state)
            : (agents.contains(where: { $0.state == "approval" }) ? Color.orange : Color.green)

        VStack(alignment: .leading, spacing: 8) {
            if let banner = activeBanner, !uiState.isExpanded {
                HStack(spacing: 9) {
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: 9, height: 9)
                        .shadow(color: indicatorColor.opacity(0.65), radius: 4)

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(banner.source)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(indicatorColor)
                        Text(banner.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    DouhuaGlassContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            Button {
                                appState.toppingsService.focusTerminal(bundleID: banner.focusBundle)
                                onDismissBanner()
                            } label: {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .douhuaGlassCircle(clear: true, interactive: true)

                            Button(l10n.dismissBtn) {
                                onDismissBanner()
                            }
                            .font(.system(size: 10.5, weight: .semibold))
                            .douhuaGlassButton(prominent: true)
                            .tint(indicatorColor)
                            .controlSize(.mini)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onToggleExpand()
                }
            } else {
                HStack(spacing: 8) {
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: 7.5, height: 7.5)
                        .shadow(color: indicatorColor.opacity(0.55), radius: 3)

                    Text(activeBanner?.title ?? agents.first?.source ?? l10n.tabToppings)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if uiState.isExpanded && appState.toppingsService.hasDismissibleNotifications {
                        Button(l10n.clearAllNotificationsBtn) {
                            onClearAllNotifications()
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .douhuaGlassButton()
                        .controlSize(.mini)
                    }

                    if !files.isEmpty {
                        Label("\(files.count)", systemImage: "tray.full.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    if !ports.isEmpty {
                        Label("\(ports.count)", systemImage: "network")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: uiState.isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onToggleExpand()
                }
            }

            if uiState.isExpanded {
                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 0.5)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 7) {
                        if agents.isEmpty && ports.isEmpty && files.isEmpty {
                            Text(appState.settings.enabledToppings.contains(.aiAgentHub)
                                 ? l10n.noActiveAIAgentsHint
                                 : l10n.toppingsIslandEmptyHint)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        }

                        ForEach(agents.prefix(6)) { agent in
                            let isPushedNotice = !agent.id.hasPrefix("auto.") && !agent.id.hasPrefix("workspace.")
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(accentColor(for: agent.state))
                                    .frame(width: 6.5, height: 6.5)
                                Text(agent.source)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(accentColor(for: agent.state))
                                Text(agent.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                DouhuaGlassContainer(spacing: 4) {
                                    HStack(spacing: 4) {
                                        Button {
                                            appState.toppingsService.focusTerminal(bundleID: agent.focusBundle)
                                            if isPushedNotice {
                                                onDismissEntry(agent.id)
                                            }
                                        } label: {
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .frame(width: 20, height: 20)
                                        }
                                        .buttonStyle(.plain)
                                        .douhuaGlassCircle(clear: true, interactive: true)

                                        Button {
                                            onDismissEntry(agent.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 20, height: 20)
                                        }
                                        .buttonStyle(.plain)
                                        .douhuaGlassCircle(clear: true, interactive: true)
                                        .help(l10n.dismissBtn)
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .douhuaGlass(cornerRadius: 10, clear: true)
                        }

                        if appState.settings.enabledToppings.contains(.aiAgentHub) {
                            ForEach(ports.prefix(4)) { port in
                                HStack(spacing: 6) {
                                    Text(":\(String(port.port))")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.green)
                                    Text(port.processName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.primary.opacity(0.86))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if ToppingsService.isSafeHTTPBrowserPort(port: port.port, processName: port.processName) {
                                        Button(l10n.openInBrowserBtn) {
                                            appState.toppingsService.openPortInBrowser(port.port, processName: port.processName)
                                        }
                                        .font(.system(size: 10, weight: .medium))
                                        .douhuaGlassButton()
                                        .controlSize(.mini)
                                    }

                                    Button {
                                        appState.toppingsService.confirmAndReleasePort(port, l10n: l10n)
                                    } label: {
                                        Label(l10n.killPortBtn, systemImage: "stop.circle.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .douhuaGlassCapsule(clear: true, interactive: true)
                                    .help(l10n.killPortBtn)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .douhuaGlass(cornerRadius: 10, clear: true)
                            }
                        }

                        if appState.settings.enabledToppings.contains(.fileDropBowl) {
                            ForEach(files.prefix(3), id: \.self) { url in
                                HStack(spacing: 6) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                        .resizable()
                                        .frame(width: 14, height: 14)
                                    Text(url.lastPathComponent)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .douhuaGlass(cornerRadius: 10, clear: true)
                                .draggable(url)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, uiState.liveBanner != nil && !uiState.isExpanded ? 9 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(
            RoundedRectangle(cornerRadius: uiState.isExpanded ? 22 : (activeBanner != nil ? 20 : 15), style: .continuous)
                .strokeBorder(
                    isDropTargeted
                        ? Color.accentColor
                        : (activeBanner != nil ? indicatorColor.opacity(0.65) : Color.clear),
                    lineWidth: (isDropTargeted || activeBanner != nil) ? 1.5 : 0
                )
        )
        .onHover { inside in
            uiState.isHovering = inside
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard appState.settings.enabledToppings.contains(.fileDropBowl) else { return false }
            appState.toppingsService.stageFileURLs(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }
}
