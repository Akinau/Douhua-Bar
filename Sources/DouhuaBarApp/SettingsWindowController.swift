import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DouhuaBarCore

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var appState: AppState?

    init(appState: AppState) {
        self.appState = appState
        super.init()
        appState.isSettingsWindowVisiblyOnScreenProvider = { [weak self] in
            guard let window = self?.window else { return false }
            return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        }
    }

    func show() {
        guard let appState else { return }

        appState.setSettingsWindowOpen(true)

        if let window {
            window.title = appState.l10n.settingsWindowTitle
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            return
        }

        let contentView = SettingsRootView(appState: appState)
        let hosting = NSHostingController(rootView: contentView)

        let win = NSWindow(contentViewController: hosting)
        win.title = appState.l10n.settingsWindowTitle
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        win.isOpaque = false
        win.backgroundColor = .clear
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.setContentSize(NSSize(width: 1040, height: 730))
        win.minSize = NSSize(width: 880, height: 600)
        win.center()
        win.isReleasedWhenClosed = false
        win.tabbingMode = .disallowed
        win.isRestorable = false
        win.delegate = self

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        appState?.setSettingsWindowOpen(false)
        if let appState, !appState.settings.hasCompletedOnboarding {
            appState.settings.hasCompletedOnboarding = true
            appState.saveSettings()
        }
    }

    func closeWindow() {
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: window?.contentView)
        window?.close()
        appState?.setSettingsWindowOpen(false)
    }
}

@MainActor
private enum SystemSettingsIconProvider {
    static let privacyAndSecurityIcon: NSImage? = {
        if let ut = UTType("com.apple.graphic-icon.privacy") {
            let img = NSWorkspace.shared.icon(for: ut)
            if img.isValid && !img.representations.isEmpty {
                return img
            }
        }
        let appexPath = "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex"
        if FileManager.default.fileExists(atPath: appexPath) {
            let img = NSWorkspace.shared.icon(forFile: appexPath)
            if img.isValid && !img.representations.isEmpty {
                return img
            }
        }
        return nil
    }()
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case menuBar
    case douhuaBar
    case styling
    case automation
    case hotkeys
    case hygiene
    case toppings
    case privacy
    case about

    var id: String { rawValue }

    func title(_ l10n: L10n) -> String {
        switch self {
        case .general: return l10n.tabGeneral
        case .menuBar: return l10n.tabMenuBar
        case .douhuaBar: return l10n.tabDouhuaBar
        case .styling: return l10n.tabStyling
        case .automation: return l10n.tabAutomation
        case .hotkeys: return l10n.tabHotkeys
        case .hygiene: return l10n.tabHygiene
        case .toppings: return l10n.tabToppings
        case .privacy: return l10n.tabPrivacy
        case .about: return l10n.tabAbout
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .menuBar: return "macwindow"
        case .douhuaBar: return "rectangle.topthird.inset.filled"
        case .styling: return "paintbrush.fill"
        case .automation: return "bolt.fill"
        case .hotkeys: return "command"
        case .hygiene: return "gauge.with.dots.needle.33percent"
        case .toppings: return "sparkles"
        case .privacy: return "hand.raised.fill"
        case .about: return "info.circle.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: return .gray
        case .menuBar: return .pink
        case .douhuaBar: return .red
        case .styling: return .purple
        case .automation: return .orange
        case .hotkeys: return .indigo
        case .hygiene: return .mint
        case .toppings: return .cyan
        case .privacy: return .blue
        case .about: return .blue
        }
    }

    @MainActor
    var customBadgeNSImage: NSImage? {
        switch self {
        case .privacy:
            return SystemSettingsIconProvider.privacyAndSecurityIcon
        default:
            return nil
        }
    }

    func searchKeywords(_ l10n: L10n) -> String {
        switch self {
        case .general:
            return "\(l10n.generalSubtitle) 开机 启动 登录 语言 悬停 延迟 滚轮 隐藏 引擎 更新 引导 launch login language hover delay scroll engine quit"
        case .menuBar:
            return "\(l10n.menuBarTabSubtitle) 预览 间距 间隔 分组 溢出 停用 捕获 spacing spacer overflow disabled recapture"
        case .douhuaBar:
            return "悬浮栏 圆角 图标 主题 玻璃 floating bar theme radius icon size"
        case .styling:
            return "样式 颜色 透明 胶囊 边框 tint color opacity pill border"
        case .automation:
            return "预设 配置 触发 电池 深色 外接 麦克风 会议 profile trigger battery dark display microphone screen sharing"
        case .hotkeys:
            return "热键 快捷键 键盘 冲突 鼠标 右键 hotkey shortcut keyboard gesture"
        case .hygiene:
            return "进程 内存 清理 退出 process memory cpu hygiene quit"
        case .toppings:
            return "小料铺 刘海 胶囊 端口 通知 提示音 暂存 AI agent port notch island sound"
        case .privacy:
            return "权限 辅助功能 屏幕录制 快照 备份 导入 导出 诊断 日志 脱敏 恢复 重置 permission accessibility screen recording snapshot backup import export diagnostics log privacy reset"
        case .about:
            return "关于 版本 许可 GitHub about version license"
        }
    }
}

private struct SettingsRootView: View {
    var appState: AppState
    @State private var selectedTab: SettingsTab = .menuBar
    @State private var sidebarQuery: String = ""

    private var filteredTabs: [SettingsTab] {
        let q = sidebarQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return SettingsTab.allCases }
        let l10n = appState.l10n
        return SettingsTab.allCases.filter {
            LayoutClassifier.fuzzyTextScore(
                query: q,
                primary: $0.title(l10n),
                corpus: "\($0.title(l10n)) \($0.searchKeywords(l10n))"
            ) > 0
        }
    }

    var body: some View {
        let l10n = appState.l10n
        NavigationSplitView {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                    TextField(l10n.searchSidebarPlaceholder, text: $sidebarQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .onChange(of: sidebarQuery) { _, _ in
                            let tabs = filteredTabs
                            if let first = tabs.first, !tabs.contains(selectedTab) {
                                selectedTab = first
                            }
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .douhuaGlassCapsule()
                .padding(.horizontal, 10)
                .padding(.top, 8)

                List(filteredTabs, selection: $selectedTab) { tab in
                    HStack(spacing: 10) {
                        if let nativeIcon = tab.customBadgeNSImage {
                            Image(nsImage: nativeIcon)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 26.5, height: 26.5)
                                .frame(width: 22, height: 22)
                                .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                .shadow(color: tab.badgeColor.opacity(0.28), radius: 3, y: 1)
                        } else {
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(tab.badgeColor.gradient)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Image(systemName: tab.systemImage)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .shadow(color: tab.badgeColor.opacity(0.28), radius: 3, y: 1)
                        }
                        Text(tab.title(l10n))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .tag(tab)
                    .padding(.vertical, 3)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 222, max: 250)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    AuthorGitHubSidebarCard(title: l10n.followAuthorGitHubTitle)

                    Divider()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(appState.isAccessibilityGranted ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text("\(l10n.accessibilityCardTitle): \(appState.isAccessibilityGranted ? l10n.grantedLabel : l10n.notGrantedLabel)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(appState.isScreenRecordingGranted ? Color.blue : Color.gray.opacity(0.6))
                            .frame(width: 8, height: 8)
                        Text("\(l10n.screenRecordingCardTitle): \(appState.isScreenRecordingGranted ? l10n.grantedLabel : l10n.optionalNotGrantedLabel)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Picker("", selection: Binding(
                            get: { appState.settings.language },
                            set: { appState.setLanguage($0) }
                        )) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.nativeDisplayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)

                        Button {
                            appState.requestExplicitQuit()
                        } label: {
                            Image(systemName: "power")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.red)
                                .frame(width: 26, height: 24)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .douhuaGlassCircle(clear: true, interactive: true, tint: .red.opacity(0.16))
                        .help(l10n.quitAppCompletelyBtn)
                    }
                }
                .padding(12)
            }
        } detail: {
            ZStack {
                NativeWindowBackdropView(material: .underWindowBackground)
                    .ignoresSafeArea()

                Group {
                    switch selectedTab {
                    case .general:
                        GeneralTabView(appState: appState)
                    case .menuBar:
                        MenuBarLivePreviewOrganizerTab(appState: appState)
                    case .douhuaBar:
                        DouhuaBarTabView(appState: appState)
                    case .styling:
                        StylingTabView(appState: appState)
                    case .automation:
                        AutomationTabView(appState: appState)
                    case .hotkeys:
                        HotkeysTabView(appState: appState)
                    case .hygiene:
                        ProcessHygieneTabView(appState: appState)
                    case .toppings:
                        ToppingsTabView(appState: appState)
                    case .privacy:
                        PrivacyRecoveryTabView(appState: appState)
                    case .about:
                        AboutLicensesTabView(appState: appState)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(NativeWindowBackdropView(material: .underWindowBackground).ignoresSafeArea())
        .onAppear {
            appState.setSettingsMenuBarPreviewActive(selectedTab == .menuBar)
        }
        .onChange(of: selectedTab) { _, newTab in
            appState.setSettingsMenuBarPreviewActive(newTab == .menuBar)
        }
    }
}

private struct AuthorGitHubSidebarCard: View {
    let title: String
    @State private var isHovered = false

    var body: some View {
        Button {
            if let url = URL(string: "https://github.com/Akinau") {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.18 : 0.11))
                        .frame(width: 28, height: 28)

                    GitHubMarkShape()
                        .fill(Color.primary)
                        .frame(width: 15, height: 15)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("github.com/Akinau")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .douhuaGlass(cornerRadius: 10, interactive: true)
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .onHover { inside in
            isHovered = inside
        }
        .help("https://github.com/Akinau")
    }
}

private struct GitHubMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        // Clean Octocat silhouette normalized to [0, 1]
        p.addEllipse(in: CGRect(x: w * 0.16, y: h * 0.24, width: w * 0.68, height: h * 0.56))
        // Left ear
        p.move(to: CGPoint(x: w * 0.22, y: h * 0.36))
        p.addLine(to: CGPoint(x: w * 0.18, y: h * 0.10))
        p.addLine(to: CGPoint(x: w * 0.40, y: h * 0.25))
        p.closeSubpath()
        // Right ear
        p.move(to: CGPoint(x: w * 0.78, y: h * 0.36))
        p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.10))
        p.addLine(to: CGPoint(x: w * 0.60, y: h * 0.25))
        p.closeSubpath()
        // Torso base
        p.addRoundedRect(
            in: CGRect(x: w * 0.34, y: h * 0.72, width: w * 0.32, height: h * 0.24),
            cornerSize: CGSize(width: w * 0.08, height: h * 0.08)
        )
        return p
    }
}

private struct TabHeroHeader: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String
    var customNSImage: NSImage? = nil

    var body: some View {
        HStack(spacing: 16) {
            if let customNSImage {
                Image(nsImage: customNSImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 58, height: 58)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: color.opacity(0.32), radius: 10, y: 4)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(color.gradient)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: color.opacity(0.32), radius: 10, y: 4)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .douhuaGlass(cornerRadius: 18)
    }
}

// MARK: - 1. General Tab

private struct GeneralTabView: View {
    @Bindable var appState: AppState

    var body: some View {
        let l10n = appState.l10n
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "gearshape.fill",
                    color: .gray,
                    title: l10n.tabGeneral,
                    subtitle: l10n.generalSubtitle
                )

                Text(l10n.appSectionHeader)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 12) {
                    HStack {
                        Label(l10n.launchAtLoginTitle, systemImage: "power")
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { appState.isLaunchAtLoginEnabled },
                            set: { appState.setLaunchAtLogin($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    Divider().opacity(0.3)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.hideDouhuaIconTitle)
                            Text(l10n.hideDouhuaIconHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $appState.settings.hideMainStatusIcon)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .onChange(of: appState.settings.hideMainStatusIcon) { _, _ in appState.saveSettings() }
                    }

                    HStack {
                        Spacer()
                        Button {
                            appState.recoverAndResetMainStatusIcon()
                        } label: {
                            Label(l10n.resetMainIconPositionBtn, systemImage: "scope")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .controlSize(.small)
                    }

                    Divider().opacity(0.3)

                    HStack {
                        Text(l10n.mainIconLabel)
                        Spacer()
                        Picker("", selection: $appState.settings.mainIconStyle) {
                            ForEach(MainIconStyle.allCases) { style in
                                Label(l10n.mainIconStyleTitle(style), systemImage: style.sfSymbolName(isExpanded: false)).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                        .onChange(of: appState.settings.mainIconStyle) { _, _ in appState.saveSettings() }
                    }

                    if appState.settings.mainIconStyle == .custom {
                        HStack {
                            Text(l10n.customTextLabel)
                            Spacer()
                            TextField("豆", text: $appState.settings.customMainIconText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                                .onChange(of: appState.settings.customMainIconText) { _, _ in appState.scheduleSave() }
                        }
                    }

                    Divider().opacity(0.3)

                    HStack {
                        Text(l10n.layoutModeLabel)
                        Spacer()
                        Picker("", selection: $appState.settings.layoutMode) {
                            ForEach(LayoutMode.allCases) { mode in
                                Text(l10n.layoutModeTitle(mode)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                        .onChange(of: appState.settings.layoutMode) { _, _ in appState.saveSettings() }
                    }

                    Divider().opacity(0.3)

                    HStack {
                        Text(l10n.languageSectionTitle)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { appState.settings.language },
                            set: { appState.setLanguage($0) }
                        )) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.nativeDisplayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 340)
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                Text(l10n.clickBehaviorTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 12) {
                    HStack {
                        Text(l10n.primaryClickLabel)
                        Spacer()
                        Picker("", selection: $appState.settings.primaryClickAction) {
                            ForEach(PrimaryClickAction.allCases) { act in
                                Text(l10n.primaryClickActionTitle(act)).tag(act)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                        .onChange(of: appState.settings.primaryClickAction) { _, _ in appState.saveSettings() }
                    }

                    Divider().opacity(0.3)

                    Toggle(l10n.startCollapsedToggle, isOn: $appState.settings.startCollapsedOnLaunch)
                        .onChange(of: appState.settings.startCollapsedOnLaunch) { _, _ in appState.saveSettings() }

                    Toggle(l10n.overflowProtectionToggle, isOn: $appState.settings.enableOverflowProtection)
                        .onChange(of: appState.settings.enableOverflowProtection) { _, _ in appState.saveSettings() }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(l10n.hidingEngineSectionTitle)
                                .font(.system(size: 13.5, weight: .medium))

                            Spacer()

                            if appState.settings.hidingEngine == .controlCenterNative {
                                if appState.hasControlCenterPlistAccess {
                                    Text(
                                        appState.isControlCenterHidingActive
                                            ? l10n.controlCenterHidingActiveStatus(appState.controlCenterConcealedCount)
                                            : l10n.nativeMacOS27HidingInactiveStatus
                                    )
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        (appState.isControlCenterHidingActive ? Color.green : Color.secondary).opacity(0.16),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(appState.isControlCenterHidingActive ? .green : .secondary)
                                } else {
                                    Text(l10n.controlCenterNeedsAccessStatus)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.orange.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                            } else if appState.settings.hidingEngine == .assessmentMode {
                                if !appState.isNativeHidingAvailable {
                                    Text(l10n.nativeMacOS27HidingUnavailableStatus)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.secondary.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(
                                        appState.isNativeHidingCurrentlyActive
                                            ? l10n.nativeMacOS27HidingActiveStatus(appState.nativeHidingConcealedCount)
                                            : l10n.nativeMacOS27HidingInactiveStatus
                                    )
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        (appState.isNativeHidingCurrentlyActive ? Color.green : Color.orange).opacity(0.16),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(appState.isNativeHidingCurrentlyActive ? .green : .orange)
                                }
                            }
                        }

                        Picker("", selection: Binding(
                            get: { appState.settings.hidingEngine },
                            set: { appState.setHidingEngine($0, promptIfNeeded: true, attachedTo: NSApp.keyWindow) }
                        )) {
                            Text(l10n.hidingEngineControlCenterOption).tag(MacOS27HidingEngine.controlCenterNative)
                            Text(l10n.hidingEngineAssessmentOption).tag(MacOS27HidingEngine.assessmentMode)
                            Text(l10n.hidingEngineClassicOption).tag(MacOS27HidingEngine.classicSpacer)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)

                        Text(
                            appState.settings.hidingEngine == .controlCenterNative
                                ? l10n.hidingEngineControlCenterDesc
                                : (appState.settings.hidingEngine == .assessmentMode
                                    ? l10n.hidingEngineAssessmentDesc
                                    : l10n.hidingEngineClassicDesc)
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                        if appState.settings.hidingEngine == .controlCenterNative
                            && (!appState.hasControlCenterPlistAccess || appState.controlCenterLastError != nil) {
                            Button(l10n.controlCenterUpgradeBannerBtn) {
                                appState.requestControlCenterPlistAccess(attachedTo: NSApp.keyWindow, switchEngineOnGrant: true)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        if let err = (appState.settings.hidingEngine == .controlCenterNative ? appState.controlCenterLastError : appState.nativeHidingLastError),
                           !err.isEmpty {
                            Text("⚠ \(err)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.orange)
                        }

                        if appState.settings.hidingEngine == .controlCenterNative
                            && !appState.controlCenterUnmatchedBundles.isEmpty {
                            Text("ℹ \(l10n.controlCenterUnmatchedHint(appState.controlCenterUnmatchedBundles))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(l10n.showForUpdatesToggle, isOn: $appState.settings.showForUpdates.isEnabled)
                        .onChange(of: appState.settings.showForUpdates.isEnabled) { _, _ in appState.saveSettings() }

                    if appState.settings.showForUpdates.isEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(l10n.visualBadgeDiffToggle, isOn: $appState.settings.showForUpdates.enableVisualBadgeDiff)
                                .font(.system(size: 12.5))
                                .onChange(of: appState.settings.showForUpdates.enableVisualBadgeDiff) { _, _ in appState.saveSettings() }
                            Text(l10n.visualBadgeDiffDesc)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            if appState.settings.showForUpdates.enableVisualBadgeDiff {
                                HStack(spacing: 10) {
                                    Text(l10n.visualDiffThresholdLabel)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    Slider(
                                        value: $appState.settings.showForUpdates.visualDifferenceThresholdPercent,
                                        in: 0.5...15.0,
                                        step: 0.5
                                    )
                                    .onChange(of: appState.settings.showForUpdates.visualDifferenceThresholdPercent) { _, _ in appState.scheduleSave() }
                                    Text(String(format: "%.1f%%", appState.settings.showForUpdates.visualDifferenceThresholdPercent))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 46, alignment: .trailing)
                                }
                            }
                        }
                        .padding(.leading, 18)
                    }

                    Toggle(l10n.hoverTriggerToggle, isOn: $appState.settings.enableHoverTrigger)
                        .onChange(of: appState.settings.enableHoverTrigger) { _, _ in appState.saveSettings() }

                    if appState.settings.enableHoverTrigger {
                        HStack(spacing: 10) {
                            Text(l10n.hoverDelayLabel)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Slider(
                                value: Binding(
                                    get: { Double(appState.settings.hoverTriggerDelayMs) },
                                    set: {
                                        appState.settings.hoverTriggerDelayMs = Int($0.rounded())
                                        appState.scheduleSave()
                                    }
                                ),
                                in: Double(DouhuaBarSettings.hoverTriggerDelayRange.lowerBound)...Double(DouhuaBarSettings.hoverTriggerDelayRange.upperBound),
                                step: 20
                            )
                            Text("\(String(appState.settings.hoverTriggerDelayMs)) ms")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .trailing)
                        }
                        .padding(.leading, 18)
                    }

                    Toggle(l10n.scrollTriggerToggle, isOn: $appState.settings.enableScrollTrigger)
                        .onChange(of: appState.settings.enableScrollTrigger) { _, _ in appState.saveSettings() }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(l10n.emptyMenuBarClickTitle)
                            Spacer()
                            Picker("", selection: $appState.settings.emptyMenuBarClickMode) {
                                Text(l10n.emptyClickDisabled).tag(EmptyMenuBarClickMode.disabled)
                                Text(l10n.emptyClickSingle).tag(EmptyMenuBarClickMode.singleClick)
                                Text(l10n.emptyClickDouble).tag(EmptyMenuBarClickMode.doubleClick)
                            }
                            .labelsHidden()
                            .frame(width: 150)
                            .onChange(of: appState.settings.emptyMenuBarClickMode) { _, _ in appState.saveSettings() }
                        }
                        Text(l10n.emptyMenuBarClickDesc)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(l10n.bigScreenAutoExpandTitle, isOn: $appState.settings.showHiddenItemsOnBigScreen)
                            .onChange(of: appState.settings.showHiddenItemsOnBigScreen) { _, _ in appState.saveSettings() }
                        if appState.settings.showHiddenItemsOnBigScreen {
                            HStack(spacing: 10) {
                                Text(l10n.bigScreenMinWidthLabel)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Slider(
                                    value: $appState.settings.bigScreenMinWidth,
                                    in: 1440...3840,
                                    step: 60
                                )
                                .onChange(of: appState.settings.bigScreenMinWidth) { _, _ in appState.scheduleSave() }
                                Text("\(Int(appState.settings.bigScreenMinWidth)) pt")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 58, alignment: .trailing)
                            }
                            .padding(.leading, 18)
                        }
                        Text(l10n.bigScreenAutoExpandDesc)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(l10n.overflowAutoFallbackTitle, isOn: $appState.settings.autoFallbackToFloatingBarOnOverflow)
                            .onChange(of: appState.settings.autoFallbackToFloatingBarOnOverflow) { _, _ in appState.saveSettings() }
                        Text(l10n.overflowAutoFallbackDesc)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Toggle(l10n.hideShownWhenRevealingToggle, isOn: $appState.settings.hideShownItemsWhenRevealingHidden)
                        .onChange(of: appState.settings.hideShownItemsWhenRevealingHidden) { _, _ in appState.saveSettings() }

                    Divider().opacity(0.3)

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "menubar.dock.rectangle")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 12))
                            .padding(.top, 2)
                        Text(l10n.dockKeepAliveHint)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack {
                        Spacer()
                        Button(role: .destructive) {
                            appState.requestExplicitQuit()
                        } label: {
                            Label(l10n.quitAppCompletelyBtn, systemImage: "power")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                Text(l10n.permissionsHeader)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 12) {
                    permissionQuickRow(
                        icon: "hand.point.up.left.fill",
                        title: l10n.accessibilityCardTitle,
                        desc: l10n.accessibilityCardDesc,
                        granted: appState.isAccessibilityGranted,
                        l10n: l10n,
                        action: { appState.requestAccessibilityWithHUD() }
                    )

                    Divider().opacity(0.3)

                    permissionQuickRow(
                        icon: "camera.viewfinder",
                        title: l10n.screenRecordingCardTitle,
                        desc: l10n.screenRecordingCardDesc,
                        granted: appState.isScreenRecordingGranted,
                        l10n: l10n,
                        action: { appState.requestScreenRecordingWithHUD() }
                    )

                    Divider().opacity(0.3)

                    HStack {
                        Button(l10n.openPermissionHUDBtn) {
                            appState.onRequestShowPermissionHUD?(.accessibility)
                        }
                        Spacer()
                        Button(l10n.relaunchOnboardingBtn) {
                            appState.onRequestOpenOnboarding?()
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
            }
            .padding(22)
        }
    }

    private func permissionQuickRow(
        icon: String,
        title: String,
        desc: String,
        granted: Bool,
        l10n: L10n,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(granted ? .green : .orange)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            if granted {
                Label(l10n.grantedLabel, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            } else {
                Button(l10n.requestAccessBtn, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - 2. Menu Bar Tab (LIVE MENU BAR PREVIEW + Horizontal Strips)

private struct MenuBarLivePreviewOrganizerTab: View {
    @Bindable var appState: AppState
    @State private var searchText: String = ""
    @State private var newGroupName: String = ""

    private func items(for section: MenuBarSection) -> [MenuBarItemSnapshot] {
        let base = appState.settings.activeProfile.sortItems(appState.items.filter { $0.section == section })
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        return LayoutClassifier.rankItems(base, query: trimmed)
    }

    var body: some View {
        let l10n = appState.l10n
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TabHeroHeader(
                    icon: "macwindow",
                    color: .pink,
                    title: l10n.tabMenuBar,
                    subtitle: l10n.menuBarTabSubtitle
                )

                // REAL-TIME TOP MENU BAR VISUAL PREVIEW
                LiveMenuBarSimulatedPreview(appState: appState)

                if appState.settings.hideMainStatusIcon {
                    HStack(spacing: 10) {
                        Image(systemName: "eye.slash.fill")
                            .foregroundStyle(.orange)
                        Text(l10n.mainIconHiddenBannerText)
                            .font(.system(size: 11.5))
                        Spacer()
                        Button(l10n.showMainIconNowBtn) {
                            appState.recoverAndResetMainStatusIcon()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if !appState.separatorEngine.isMainToggleVisiblyOnscreen() {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(l10n.mainIconCrowdedBannerText)
                            .font(.system(size: 11.5))
                        Spacer()
                        Button(l10n.resetMainIconPositionBtn) {
                            appState.recoverAndResetMainStatusIcon()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Action & Profile Toolbar
                HStack(spacing: 10) {
                    Picker("", selection: Binding(
                        get: { appState.settings.activeProfileId },
                        set: { appState.switchProfile(to: $0) }
                    )) {
                        ForEach(appState.settings.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)

                    Picker("", selection: Binding(
                        get: { appState.displayMode },
                        set: { appState.setDisplayMode($0) }
                    )) {
                        Text(l10n.modeCollapsed).tag(SeparatorDisplayMode.collapsed)
                        Text(l10n.modeExpanded).tag(SeparatorDisplayMode.hiddenExpandedInline)
                        Text(l10n.modeShowAll).tag(SeparatorDisplayMode.allExpandedForOrganizing)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)

                    Spacer()

                    Button {
                        appState.confirmAndApplySmartOrganization()
                    } label: {
                        Label(l10n.smartOrganizeBtn, systemImage: "wand.and.stars")
                    }
                    .disabled(appState.isReordering)

                    Button {
                        Task { await appState.recaptureAllMenuBarGlyphs() }
                    } label: {
                        Label(l10n.recapturePreviewsBtn, systemImage: "arrow.clockwise")
                    }
                }

                if appState.effectiveHidingEngine == .assessmentMode
                    || (appState.settings.hidingEngine == .controlCenterNative && (!appState.hasControlCenterPlistAccess || appState.controlCenterLastError != nil)) {
                    HStack(spacing: 10) {
                        Image(systemName: "moon.stars.fill")
                            .foregroundStyle(.blue)
                        Text(appState.controlCenterLastError ?? l10n.controlCenterUpgradeBannerTitle)
                            .font(.system(size: 11.5))
                        Spacer()
                        Button(l10n.controlCenterUpgradeBannerBtn) {
                            if appState.hasControlCenterPlistAccess && appState.controlCenterLastError == nil {
                                appState.setHidingEngine(.controlCenterNative, promptIfNeeded: false)
                            } else {
                                appState.requestControlCenterPlistAccess(attachedTo: NSApp.keyWindow, switchEngineOnGrant: true)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if appState.isSystemOverflowDetected && appState.isNativeHidingAvailable && appState.effectiveHidingEngine == .classicSpacer {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .foregroundStyle(.blue)
                        Text(l10n.overflowNativeBannerTitle)
                            .font(.system(size: 11.5))
                        Spacer()
                        Button(l10n.overflowNativeBannerBtn) {
                            appState.setUseNativeMacOS27Hiding(true)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !appState.isAccessibilityGranted {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(l10n.accessibilityCardDesc)
                            .font(.system(size: 12))
                        Spacer()
                        Button(l10n.openPermissionHUDBtn) {
                            appState.requestAccessibilityWithHUD()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(spacing: 10) {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(l10n.filterPlaceholder, text: $searchText)
                            .textFieldStyle(.plain)
                    }
                    .padding(7)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Button {
                        appState.toggleFocusMode()
                    } label: {
                        Label(l10n.focusModeBadge, systemImage: appState.isFocusModeActive ? "moon.fill" : "moon")
                    }
                    .tint(appState.isFocusModeActive ? .purple : .secondary)

                    Button {
                        appState.toggleFloatingBar()
                    } label: {
                        Label(l10n.previewFloatingBarBtn, systemImage: "rectangle.topthird.inset.filled")
                    }
                }

                if let message = appState.statusBannerMessage {
                    HStack {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(message).font(.system(size: 12))
                        Spacer()
                        Button { appState.statusBannerMessage = nil } label: {
                            Image(systemName: "xmark").font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                // FULL-WIDTH REALISTIC HORIZONTAL BARS (Shown / Hidden / Always Hidden)
                ForEach(MenuBarSection.allCases) { section in
                    MenuBarHorizontalSectionStrip(
                        section: section,
                        items: items(for: section),
                        appState: appState
                    )
                }

                // Spacer Palette
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.spacersPaletteTitle, systemImage: "rectangle.split.3x1")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button(l10n.addSpacerBtn) {
                            guard appState.settings.spacers.count < 5 else { return }
                            appState.settings.spacers.append(SpacerItemConfig(isEnabled: true, style: .verticalLine, width: 18))
                            appState.saveSettings()
                        }
                        .disabled(appState.settings.spacers.count >= 5)
                    }
                    Text(l10n.dragToAddSpacerHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach($appState.settings.spacers) { $spacer in
                        HStack(spacing: 10) {
                            Toggle(l10n.enabledLabel, isOn: $spacer.isEnabled)
                                .onChange(of: spacer.isEnabled) { _, _ in appState.saveSettings() }
                            Picker(l10n.styleLabel, selection: $spacer.style) {
                                ForEach(SpacerStyle.allCases) { st in
                                    Text(l10n.spacerStyleTitle(st)).tag(st)
                                }
                            }
                            .frame(width: 145)
                            .onChange(of: spacer.style) { _, _ in appState.saveSettings() }
                            if spacer.style == .customText {
                                TextField("", text: $spacer.customText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 55)
                                    .onChange(of: spacer.customText) { _, _ in appState.scheduleSave() }
                            }
                            Text("\(l10n.widthLabel) \(Int(spacer.width))px")
                                .font(.caption)
                                .frame(width: 72)
                            Slider(value: $spacer.width, in: 8...64, step: 2)
                                .frame(width: 120)
                                .onChange(of: spacer.width) { _, _ in appState.scheduleSave() }
                            Spacer()
                            Button(role: .destructive) {
                                let sid = spacer.id
                                appState.settings.spacers.removeAll { $0.id == sid }
                                appState.saveSettings()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)

                // Item Groups (PRD §2.1.4 ②)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.groupsSectionTitle, systemImage: "folder.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        TextField(l10n.groupsSectionTitle, text: $newGroupName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 140)
                        Button(l10n.addGroupBtn) {
                            appState.addGroupToActiveProfile(name: newGroupName)
                            newGroupName = ""
                        }
                        .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ForEach(appState.settings.activeProfile.groups) { group in
                        HStack(spacing: 8) {
                            Image(systemName: group.pinAsMenuBarFolder ? group.folderIconSymbol : group.iconName)
                                .foregroundStyle(Color.accentColor)
                            Text(group.name)
                                .font(.system(size: 12.5, weight: .medium))
                            Text("(\(group.canonicalIDs.count))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Toggle(l10n.subBarPinFolderToggle, isOn: Binding(
                                get: { group.pinAsMenuBarFolder },
                                set: { enabled in
                                    if let pIdx = appState.settings.profiles.firstIndex(where: { $0.id == appState.settings.activeProfileId }),
                                       let gIdx = appState.settings.profiles[pIdx].groups.firstIndex(where: { $0.id == group.id }) {
                                        appState.settings.profiles[pIdx].groups[gIdx].pinAsMenuBarFolder = enabled
                                        appState.saveSettings()
                                    }
                                }
                            ))
                            .font(.system(size: 11))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .help(l10n.subBarPinFolderDesc)

                            Button(role: .destructive) {
                                appState.deleteGroupFromActiveProfile(id: group.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)

                // Overflow Status Strip
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(l10n.overflowItemsTitle, systemImage: "arrow.uturn.left.circle")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Text(
                            !appState.automaticOverflowBundleIDs.isEmpty
                                ? "\(appState.automaticOverflowBundleIDs.count) · \(l10n.overflowBadge)"
                                : (appState.isOverflowCollapsed ? l10n.overflowBadge : "0")
                        )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(l10n.overflowItemsHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)

                // Disabled System Items Strip (from com.apple.controlcenter.plist)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.disabledItemsTitle, systemImage: "eye.slash.circle")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button(l10n.openSystemMenuBarSettingsBtn) {
                            appState.systemMenuBarPrefs.openSystemMenuBarSettings()
                        }
                        .controlSize(.small)
                    }

                    if appState.disabledSystemItems.isEmpty {
                        Text(l10n.disabledItemsHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(appState.disabledSystemItems) { sysItem in
                                    HStack(spacing: 6) {
                                        Image(systemName: sysItem.sfSymbolName)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.blue)
                                        Text(l10n.disabledSystemModuleTitle(sysItem.localizedKey))
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                        Text(l10n.disabledItemsHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)

                // Control Center Native System Modules Quick Toggle Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.systemModulesManageTitle, systemImage: "switch.2")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button(l10n.systemModulesRestoreBtn) {
                            appState.restoreJournaledSystemModules()
                        }
                        .controlSize(.small)
                        Button(l10n.openSystemMenuBarSettingsBtn) {
                            appState.systemMenuBarPrefs.openSystemMenuBarSettings()
                        }
                        .controlSize(.small)
                    }
                    Text(l10n.systemModulesManageDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], spacing: 8) {
                        ForEach(appState.managedSystemModules, id: \.info.id) { entry in
                            HStack(spacing: 6) {
                                Image(systemName: entry.info.sfSymbolName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(entry.isVisible ? Color.accentColor : .secondary)
                                    .frame(width: 16)
                                Text(l10n.disabledSystemModuleTitle(entry.info.localizedKey))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Toggle("", isOn: Binding(
                                    get: { entry.isVisible },
                                    set: { newVal in
                                        appState.setSystemModuleVisible(moduleKey: entry.info.moduleKey, isVisible: newVal)
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)
                .onAppear {
                    appState.refreshManagedSystemModules()
                }

                // Menu Bar Item Spacing Customizer (NSStatusItemSpacing)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(l10n.spacingTitle, systemImage: "arrow.left.and.line.vertical.and.arrow.right")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { appState.spacingPreset },
                            set: { appState.setSpacingPreset($0) }
                        )) {
                            ForEach(MenuBarSpacingPreset.allCases) { preset in
                                Text(l10n.spacingPresetTitle(preset)).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                    }
                    Text(l10n.spacingHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)
            }
            .padding(22)
        }
    }
}

private struct LiveMenuBarSimulatedPreview: View {
    var appState: AppState

    var body: some View {
        let l10n = appState.l10n
        var shown: [MenuBarItemSnapshot] = []
        var hidden: [MenuBarItemSnapshot] = []
        for item in appState.items {
            if item.section == .alwaysShown {
                if !appState.isFocusModeActive || item.isSystemItem {
                    shown.append(item)
                }
            } else if item.section == .hidden && !appState.isFocusModeActive {
                hidden.append(item)
            }
        }
        let shownItems = appState.settings.activeProfile.sortItems(shown)
        let hiddenItems = appState.settings.activeProfile.sortItems(hidden)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(l10n.liveMenuBarPreviewTitle, systemImage: "sparkles.tv")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(appState.isScreenRecordingGranted ? "Live Pixel Snapshots" : "App Icon Preview")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .top) {
                // Simulated macOS 27 wallpaper gradient backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.90, green: 0.42, blue: 0.25),
                        Color(red: 0.46, green: 0.22, blue: 0.68),
                        Color(red: 0.14, green: 0.22, blue: 0.48)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Top simulated menu bar strip
                HStack(spacing: 12) {
                    // Left app menus
                    HStack(spacing: 10) {
                        Image(systemName: "apple.logo")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Douhua Bar")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("File").font(.system(size: 11.5))
                        Text("Edit").font(.system(size: 11.5))
                        Text("View").font(.system(size: 11.5))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(previewPillBackground(isLeft: true))

                    Spacer()

                    // Right status items strip (always rendered in crisp light-on-dark polarity matching the dark simulated bar)
                    let _ = appState.snapshotRevision
                    let hasLiveClock = shownItems.contains { $0.key.axIdentifier == "ControlCenter.Clock" }
                    let mainToggleMinX: Double? = {
                        guard !appState.settings.hideMainStatusIcon,
                              let m = appState.separatorEngine.currentBoundaries().mainToggleMinX,
                              ScreenMenuBarBounds.isOnscreen(CodableRect(x: m, y: 0, width: 24, height: 24)) else {
                            return nil
                        }
                        return m
                    }()
                    let previewShown = Array(shownItems.prefix(14))
                    let leftOfMainToggle: [MenuBarItemSnapshot] = {
                        guard let mainToggleMinX else { return [] }
                        return previewShown.filter { !$0.isOffscreen && $0.bounds.midX < mainToggleMinX - 2.0 }
                    }()
                    let rightOfMainToggle: [MenuBarItemSnapshot] = {
                        guard let mainToggleMinX else { return previewShown }
                        return previewShown.filter { $0.isOffscreen || $0.bounds.midX >= mainToggleMinX - 2.0 }
                    }()
                    HStack(spacing: 8) {
                        if appState.displayMode != .collapsed {
                            ForEach(hiddenItems.prefix(12)) { item in
                                let img = appState.icon(for: item)
                                Image(nsImage: img)
                                    .renderingMode(img.isTemplate ? .template : .original)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(height: 17)
                                    .opacity(0.82)
                            }
                            Text("│")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.6))
                        }

                        if mainToggleMinX == nil && !appState.settings.hideMainStatusIcon {
                            mainTogglePreviewIcon()
                        }

                        ForEach(leftOfMainToggle) { item in
                            let img = appState.icon(for: item)
                            Image(nsImage: img)
                                .renderingMode(img.isTemplate ? .template : .original)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(height: 17)
                        }

                        if mainToggleMinX != nil && !appState.settings.hideMainStatusIcon {
                            mainTogglePreviewIcon()
                        }

                        ForEach(rightOfMainToggle) { item in
                            let img = appState.icon(for: item)
                            Image(nsImage: img)
                                .renderingMode(img.isTemplate ? .template : .original)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(height: 17)
                        }

                        if !hasLiveClock {
                            Text(Date.now, format: .dateTime.hour().minute())
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(previewPillBackground(isLeft: false))
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
            }
        }
        .padding(12)
        .douhuaGlass(cornerRadius: 14)
    }

    @ViewBuilder
    private func mainTogglePreviewIcon() -> some View {
        if appState.isFocusModeActive {
            Image(systemName: "moon.fill")
                .font(.system(size: 12, weight: .semibold))
        } else {
            switch appState.settings.mainIconStyle {
            case .custom:
                let custom = appState.settings.customMainIconText.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(custom.isEmpty ? "豆" : String(custom.prefix(4)))
                    .font(.system(size: 11, weight: .semibold))
            case .douhuaBowl:
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 11.5, weight: .semibold))
            default:
                Image(systemName: appState.settings.mainIconStyle.sfSymbolName(isExpanded: appState.displayMode != .collapsed))
                    .font(.system(size: 12, weight: .semibold))
            }
        }
    }

    @ViewBuilder
    private func previewPillBackground(isLeft: Bool) -> some View {
        let st = appState.settings.menuBarStyling
        if st.isEnabled && st.style != .none {
            RoundedRectangle(cornerRadius: st.cornerRadius * 0.75, style: .continuous)
                .fill(Color.fromHex(st.tintHex).opacity(max(0.25, st.opacity)))
                .overlay(
                    RoundedRectangle(cornerRadius: st.cornerRadius * 0.75, style: .continuous)
                        .strokeBorder(st.showBorderHighlight ? Color.white.opacity(0.25) : Color.clear, lineWidth: 0.75)
                )
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.black.opacity(0.22))
        }
    }
}

private struct WrappingFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = max(240, proposal.width ?? 680)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: max(40, y + rowHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct MenuBarHorizontalSectionStrip: View {
    let section: MenuBarSection
    let items: [MenuBarItemSnapshot]
    var appState: AppState

    @State private var isDropTargeted: Bool = false

    var body: some View {
        let l10n = appState.l10n
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(l10n.sectionTitle(section), systemImage: section.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                Text("(\(items.count))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(l10n.sectionSubtitle(section))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                if items.isEmpty && appState.settings.newItemsDefaultSection != section {
                    Text(l10n.dropHereHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .center)
                        .padding(.horizontal, 16)
                } else {
                    if appState.settings.newItemsDefaultSection == section {
                        Button {
                            let next: MenuBarSection = (section == .alwaysShown) ? .hidden : .alwaysShown
                            appState.setNewItemsDefaultSection(next)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(l10n.newItemsMarkerText)
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.pink.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(l10n.newItemsBadgeTooltip)
                    }

                    ForEach(items) { item in
                        MenuBarStripItemChip(item: item, appState: appState)
                            .draggable(item.key.canonicalID)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .douhuaGlass(cornerRadius: 12, interactive: true)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .dropDestination(for: String.self) { droppedIDs, _ in
                guard let firstID = droppedIDs.first,
                      let target = appState.items.first(where: { $0.key.canonicalID == firstID || $0.id == firstID }) else {
                    return false
                }
                appState.moveItem(target, to: section)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }
        }
    }
}

private struct MenuBarStripItemChip: View {
    let item: MenuBarItemSnapshot
    var appState: AppState

    var body: some View {
        let _ = appState.snapshotRevision
        let l10n = appState.l10n
        let liveSnap = appState.liveSnapshotIfAvailable(for: item)
        let isUltraWideSystemClock = (item.key.axIdentifier == "ControlCenter.Clock") && ((liveSnap?.size.width ?? 0) > 68)
        HStack(spacing: 6) {
            if isUltraWideSystemClock {
                Image(systemName: "clock")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 18, height: 18)
            } else {
                let img = appState.icon(for: item)
                Image(nsImage: img)
                    .renderingMode(img.isTemplate ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.primary)
                    .frame(
                        minWidth: 18,
                        maxWidth: liveSnap != nil ? 64 : 20,
                        maxHeight: 18
                    )
            }

            Text(item.displayName)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)

            if !item.isMovable {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .douhuaGlass(cornerRadius: 10, clear: true, interactive: true)
        .help("\(item.displayName) (\(item.ownerName))")
        .contextMenu {
            Button(l10n.triggerMenuAction) {
                appState.activateItem(item)
            }
            Button(l10n.triggerRightClickAction) {
                appState.activateItem(item, clickKind: .right)
            }
            if item.isMovable {
                Divider()
                Button(l10n.moveLeftInSection) {
                    appState.shiftItemWithinSection(item, towardLeft: true)
                }
                Button(l10n.moveRightInSection) {
                    appState.shiftItemWithinSection(item, towardLeft: false)
                }
            }
            Divider()
            ForEach(MenuBarSection.allCases) { target in
                Button(l10n.moveToSection(target)) {
                    appState.moveItem(item, to: target)
                }
                .disabled(item.section == target)
            }
            if !appState.settings.activeProfile.groups.isEmpty {
                Divider()
                ForEach(appState.settings.activeProfile.groups) { group in
                    let inGroup = group.canonicalIDs.contains(item.key.canonicalID)
                    Button {
                        appState.toggleItemInGroup(canonicalID: item.key.canonicalID, groupID: group.id)
                    } label: {
                        Label(group.name, systemImage: inGroup ? "checkmark.circle.fill" : "folder")
                    }
                }
            }
        }
    }
}

// MARK: - 3. Douhua Bar Tab (Live Floating Bar Preview)

private struct DouhuaBarTabView: View {
    @Bindable var appState: AppState
    @State private var glassTintColor: Color = .blue

    var body: some View {
        let l10n = appState.l10n
        let previewItems = appState.settings.activeProfile.sortItems(
            appState.items.filter { $0.section != .alwaysShown }
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "rectangle.topthird.inset.filled",
                    color: .red,
                    title: l10n.tabDouhuaBar,
                    subtitle: l10n.douhuaBarSubtitle
                )

                // Live Interactive Wallpaper + Floating Glass Bar Preview
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(l10n.floatingBarLivePreviewTitle)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button(l10n.previewFloatingBarBtn) {
                            appState.toggleFloatingBar()
                        }
                        .controlSize(.small)
                    }

                    ZStack(alignment: .topTrailing) {
                        LinearGradient(
                            colors: [
                                Color(red: 0.16, green: 0.30, blue: 0.56),
                                Color(red: 0.42, green: 0.22, blue: 0.52),
                                Color(red: 0.88, green: 0.44, blue: 0.30)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .trailing, spacing: 8) {
                            // Top simulated menu bar
                            HStack(spacing: 8) {
                                Image(systemName: appState.settings.mainIconStyle.sfSymbolName(isExpanded: true))
                                Image(systemName: "wifi")
                                Image(systemName: "battery.100percent")
                                Text(Date.now, format: .dateTime.hour().minute())
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.28), in: Capsule())

                            // Simulated Liquid Glass horizontal menu-bar-style Douhua Bar
                            HStack(spacing: 8) {
                                if previewItems.isEmpty {
                                    ForEach(["antenna.radiowaves.left.and.right", "speaker.wave.2.fill", "moon.fill", "lock.shield", "externaldrive.fill"], id: \.self) { sym in
                                        Image(systemName: sym)
                                            .font(.system(size: max(13, appState.settings.floatingBarIconSize * 0.56)))
                                            .frame(height: max(18, appState.settings.floatingBarIconSize * 0.78))
                                            .padding(.horizontal, 4)
                                    }
                                } else {
                                    let _ = appState.snapshotRevision
                                    ForEach(previewItems.prefix(8)) { item in
                                        let snap = appState.liveSnapshotIfAvailable(for: item)
                                        let previewIcon = appState.icon(for: item)
                                        Image(nsImage: previewIcon)
                                            .resizable()
                                            .renderingMode(previewIcon.isTemplate ? .template : .original)
                                            .interpolation(.high)
                                            .aspectRatio(contentMode: .fit)
                                            .foregroundStyle(.primary)
                                            .frame(
                                                maxWidth: snap != nil ? 96 : max(18, appState.settings.floatingBarIconSize * 0.78),
                                                maxHeight: max(18, appState.settings.floatingBarIconSize * 0.78)
                                            )
                                            .padding(.horizontal, 3)
                                    }
                                }
                            }
                            .foregroundStyle(.white)
                            .environment(\.colorScheme, .dark)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .douhuaGlass(
                                cornerRadius: CGFloat(appState.settings.floatingBarCornerRadius),
                                clear: appState.settings.floatingBarTheme == .liquidGlassClear,
                                tint: appState.settings.floatingBarTheme == .tintedAccent ? glassTintColor.opacity(0.35) : nil
                            )
                        }
                        .padding(14)
                    }
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 14) {
                    Picker(l10n.glassStyleLabel, selection: $appState.settings.floatingBarTheme) {
                        ForEach(FloatingBarTheme.allCases) { theme in
                            Text(l10n.floatingBarThemeTitle(theme)).tag(theme)
                        }
                    }
                    .onChange(of: appState.settings.floatingBarTheme) { _, _ in appState.saveSettings() }

                    if appState.settings.floatingBarTheme == .tintedAccent {
                        ColorPicker(l10n.tintColorLabel, selection: $glassTintColor)
                            .onChange(of: glassTintColor) { _, newColor in
                                if let hex = newColor.toHexString() {
                                    appState.settings.floatingBarTintHex = hex
                                    appState.scheduleSave()
                                }
                            }
                    }

                    HStack {
                        Text("\(l10n.cornerRadiusLabel): \(Int(appState.settings.floatingBarCornerRadius)) pt")
                            .frame(width: 150, alignment: .leading)
                        Slider(value: $appState.settings.floatingBarCornerRadius, in: 8...26, step: 1)
                            .onChange(of: appState.settings.floatingBarCornerRadius) { _, _ in appState.scheduleSave() }
                    }

                    HStack {
                        Text("\(l10n.iconSizeLabel): \(Int(appState.settings.floatingBarIconSize)) pt")
                            .frame(width: 150, alignment: .leading)
                        Slider(value: $appState.settings.floatingBarIconSize, in: 20...42, step: 2)
                            .onChange(of: appState.settings.floatingBarIconSize) { _, _ in appState.scheduleSave() }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 16)

                // Auto-Collapse Behavior Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(l10n.autoCollapseCardTitle)
                                .font(.headline)
                            Text(l10n.autoCollapseCardDesc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { appState.settings.activeProfile.autoCollapseEnabled },
                            set: { appState.updateActiveProfileAutoCollapse(enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    if appState.settings.activeProfile.autoCollapseEnabled {
                        Divider().opacity(0.25)
                        HStack {
                            Text("\(l10n.autoCollapseDelaySecLabel): \(Int(appState.settings.activeProfile.autoCollapseDelay)) s")
                                .frame(width: 150, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { appState.settings.activeProfile.autoCollapseDelay },
                                    set: { appState.updateActiveProfileAutoCollapse(delay: $0) }
                                ),
                                in: BarProfile.autoCollapseDelayRange,
                                step: 1
                            )
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 16)
            }
            .padding(22)
        }
        .onAppear {
            glassTintColor = Color.fromHex(appState.settings.floatingBarTintHex)
        }
        .onChange(of: appState.settings.floatingBarTintHex) { _, newHex in
            if glassTintColor.toHexString()?.caseInsensitiveCompare(newHex) != .orderedSame {
                glassTintColor = Color.fromHex(newHex)
            }
        }
    }
}

// MARK: - 4. Styling Tab

private struct StylingTabView: View {
    @Bindable var appState: AppState
    @State private var barTintColor: Color = .indigo

    var body: some View {
        let l10n = appState.l10n
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "paintbrush.fill",
                    color: .purple,
                    title: l10n.tabStyling,
                    subtitle: l10n.stylingSubtitle
                )

                // Live Menu Bar Styling Preview
                LiveMenuBarSimulatedPreview(appState: appState)

                if !appState.isAccessibilityGranted && appState.settings.menuBarStyling.isEnabled && appState.settings.menuBarStyling.style == .separatePills {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text(l10n.accessibilityCardDesc)
                            .font(.caption)
                        Spacer()
                        Button(l10n.openPermissionHUDBtn) {
                            appState.requestAccessibilityWithHUD()
                        }
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 14) {
                    Toggle(l10n.menuBarStylingToggle, isOn: $appState.settings.menuBarStyling.isEnabled)
                        .toggleStyle(.switch)
                        .onChange(of: appState.settings.menuBarStyling.isEnabled) { _, _ in appState.saveSettings() }

                    Picker(l10n.styleLabel, selection: $appState.settings.menuBarStyling.style) {
                        ForEach(MenuBarPillStyle.allCases) { st in
                            Text(l10n.menuBarPillStyleTitle(st)).tag(st)
                        }
                    }
                    .onChange(of: appState.settings.menuBarStyling.style) { _, _ in appState.saveSettings() }

                    ColorPicker(l10n.tintColorLabel, selection: $barTintColor)
                        .onChange(of: barTintColor) { _, newColor in
                            if let hex = newColor.toHexString() {
                                appState.settings.menuBarStyling.tintHex = hex
                                appState.scheduleSave()
                            }
                        }

                    HStack {
                        Text("\(l10n.menuBarStylingOpacity): \(Int(appState.settings.menuBarStyling.opacity * 100))%")
                            .frame(width: 150, alignment: .leading)
                        Slider(value: $appState.settings.menuBarStyling.opacity, in: 0.08...0.75, step: 0.02)
                            .onChange(of: appState.settings.menuBarStyling.opacity) { _, _ in appState.scheduleSave() }
                    }

                    HStack {
                        Text("\(l10n.cornerRadiusLabel): \(Int(appState.settings.menuBarStyling.cornerRadius)) pt")
                            .frame(width: 150, alignment: .leading)
                        Slider(value: $appState.settings.menuBarStyling.cornerRadius, in: 4...16, step: 1)
                            .onChange(of: appState.settings.menuBarStyling.cornerRadius) { _, _ in appState.scheduleSave() }
                    }

                    Toggle(l10n.menuBarStylingBorder, isOn: $appState.settings.menuBarStyling.showBorderHighlight)
                        .onChange(of: appState.settings.menuBarStyling.showBorderHighlight) { _, _ in appState.saveSettings() }

                    Divider().opacity(0.3)

                    Toggle(l10n.roundTopCornersTitle, isOn: $appState.settings.menuBarStyling.roundTopScreenCorners)
                        .onChange(of: appState.settings.menuBarStyling.roundTopScreenCorners) { _, _ in appState.saveSettings() }

                    if appState.settings.menuBarStyling.roundTopScreenCorners {
                        HStack {
                            Text("\(l10n.roundTopCornersRadiusLabel): \(Int(appState.settings.menuBarStyling.screenCornerRadius)) pt")
                                .frame(width: 150, alignment: .leading)
                            Slider(value: $appState.settings.menuBarStyling.screenCornerRadius, in: 6...28, step: 1)
                                .onChange(of: appState.settings.menuBarStyling.screenCornerRadius) { _, _ in appState.scheduleSave() }
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
            }
            .padding(22)
        }
        .onAppear {
            barTintColor = Color.fromHex(appState.settings.menuBarStyling.tintHex)
        }
        .onChange(of: appState.settings.menuBarStyling.tintHex) { _, newHex in
            if barTintColor.toHexString()?.caseInsensitiveCompare(newHex) != .orderedSame {
                barTintColor = Color.fromHex(newHex)
            }
        }
    }
}

// MARK: - 5. Automation & Profiles Tab

private struct AutomationTabView: View {
    @Bindable var appState: AppState
    @State private var newProfileName: String = ""
    @State private var newTriggerName: String = ""
    @State private var newConditionChoice: ConditionChoice = .batteryPower
    @State private var newActionChoice: ActionChoice = .switchProfile
    @State private var newAppBundleID: String = "us.zoom.xos"
    @State private var newAppDisplayName: String = "Zoom"
    @State private var newWiFiSSID: String = ""
    @State private var newBatteryPercent: Int = 25
    @State private var newStartHour: Int = 22
    @State private var newStartMinuteStep: Int = 0
    @State private var newEndHour: Int = 7
    @State private var newEndMinuteStep: Int = 0
    @State private var newRestorationPolicy: TriggerRestorationPolicy = .restorePrevious
    @State private var newTargetProfileID: UUID?

    private enum ActionChoice: String, CaseIterable, Identifiable {
        case switchProfile, revealHidden, collapseHidden, openFloatingBar
        var id: String { rawValue }
        func label(_ l10n: L10n, fallbackProfileID: UUID) -> String {
            switch self {
            case .switchProfile: return l10n.triggerActionSummary(.switchProfile(profileId: fallbackProfileID))
            case .revealHidden: return l10n.triggerActionSummary(.revealHiddenSection)
            case .collapseHidden: return l10n.triggerActionSummary(.collapseHiddenSection)
            case .openFloatingBar: return l10n.triggerActionSummary(.openFloatingBar)
            }
        }
    }

    private enum ConditionChoice: String, CaseIterable, Identifiable {
        case batteryPower, acPower, darkMode, lightMode, builtInOnly, externalDisplay, microphoneActive, screenSharingActive, frontmostApp, wifiSSID, batteryBelow, timeSchedule
        var id: String { rawValue }
        func label(_ l10n: L10n) -> String {
            switch self {
            case .batteryPower: return l10n.triggerConditionSummary(.batteryPower)
            case .acPower: return l10n.triggerConditionSummary(.acPower)
            case .darkMode: return l10n.triggerConditionSummary(.darkMode)
            case .lightMode: return l10n.triggerConditionSummary(.lightMode)
            case .builtInOnly: return l10n.triggerConditionSummary(.builtInDisplayOnly)
            case .externalDisplay: return l10n.triggerConditionSummary(.externalDisplayConnected)
            case .microphoneActive: return l10n.triggerConditionSummary(.microphoneActive)
            case .screenSharingActive: return l10n.triggerConditionSummary(.screenSharingActive)
            case .frontmostApp: return l10n.triggerConditionSummary(.frontmostApp(bundleIdentifier: "", appName: "App"))
            case .wifiSSID: return l10n.triggerCondWiFiSSID
            case .batteryBelow: return l10n.triggerCondBatteryBelow
            case .timeSchedule: return l10n.triggerCondTimeSchedule
            }
        }
    }

    var body: some View {
        let l10n = appState.l10n
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "bolt.fill",
                    color: .orange,
                    title: l10n.tabAutomation,
                    subtitle: l10n.triggersTitle
                )

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l10n.profilesTitle).font(.headline)
                        Spacer()
                        Button(l10n.importProfilesBtn) { importConfigPanel() }
                        Button(l10n.exportProfilesBtn) { exportConfigPanel() }
                        TextField(l10n.newProfilePlaceholder, text: $newProfileName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 130)
                        Button(l10n.createProfileBtn) {
                            let trimmed = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            let profile = BarProfile(name: trimmed, iconName: "sparkles")
                            appState.settings.profiles.append(profile)
                            appState.switchProfile(to: profile.id)
                            newProfileName = ""
                        }
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ForEach($appState.settings.profiles) { $profile in
                        HStack(spacing: 10) {
                            Button {
                                appState.switchProfile(to: profile.id)
                            } label: {
                                Image(systemName: appState.settings.activeProfileId == profile.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(appState.settings.activeProfileId == profile.id ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.borderless)

                            TextField("", text: $profile.name)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 150)
                                .onChange(of: profile.name) { _, _ in appState.scheduleSave() }

                            Toggle(l10n.preferFloatingBarToggle, isOn: $profile.preferFloatingBar)
                                .onChange(of: profile.preferFloatingBar) { _, _ in appState.saveSettings() }

                            Toggle(l10n.autoCollapseToggle, isOn: $profile.autoCollapseEnabled)
                                .onChange(of: profile.autoCollapseEnabled) { _, _ in appState.saveSettings() }

                            if profile.autoCollapseEnabled {
                                Stepper(l10n.secondsSuffix(Int(profile.autoCollapseDelay)), value: $profile.autoCollapseDelay, in: BarProfile.autoCollapseDelayRange, step: 1)
                                    .onChange(of: profile.autoCollapseDelay) { _, _ in appState.scheduleSave() }
                            }

                            Spacer()

                            if appState.settings.profiles.count > 1 {
                                Button(role: .destructive) {
                                    appState.confirmAndDeleteProfile(id: profile.id)
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 12) {
                    Text(l10n.triggersTitle).font(.headline)

                    ForEach($appState.settings.triggers) { $trigger in
                        HStack(spacing: 10) {
                            Toggle("", isOn: $trigger.isEnabled)
                                .labelsHidden()
                                .onChange(of: trigger.isEnabled) { _, _ in appState.saveSettings() }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(trigger.name).font(.system(size: 13, weight: .medium))
                                Text("\(l10n.triggerConditionSummary(trigger.condition)) → \(describeAction(trigger.action, l10n: l10n))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: $trigger.restorationPolicy) {
                                Text(l10n.triggerRestoreKeepApplied).tag(TriggerRestorationPolicy.keepApplied)
                                Text(l10n.triggerRestorePrevious).tag(TriggerRestorationPolicy.restorePrevious)
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 140)
                            .onChange(of: trigger.restorationPolicy) { _, _ in appState.saveSettings() }
                            Button(role: .destructive) {
                                let tid = trigger.id
                                appState.settings.triggers.removeAll { $0.id == tid }
                                appState.saveSettings()
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                        }
                    }

                    Divider().opacity(0.3)

                    Text(l10n.addTriggerTitle).font(.subheadline.weight(.medium))

                    HStack(spacing: 8) {
                        TextField(l10n.triggerNamePlaceholder, text: $newTriggerName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 160)

                        Picker("", selection: $newConditionChoice) {
                            ForEach(ConditionChoice.allCases) { choice in
                                Text(choice.label(l10n)).tag(choice)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)

                        if newConditionChoice == .frontmostApp {
                            TextField("Bundle ID", text: $newAppBundleID)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 115)
                            TextField("App", text: $newAppDisplayName)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 75)
                        } else if newConditionChoice == .wifiSSID {
                            TextField(l10n.triggerWiFiPlaceholder, text: $newWiFiSSID)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 160)
                        } else if newConditionChoice == .batteryBelow {
                            Stepper("\(newBatteryPercent)%", value: $newBatteryPercent, in: 5...95, step: 5)
                                .frame(width: 110)
                        } else if newConditionChoice == .timeSchedule {
                            HStack(spacing: 4) {
                                Text(l10n.triggerStartTimeLabel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $newStartHour) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d", h)).tag(h)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 56)
                                Text(":")
                                Picker("", selection: $newStartMinuteStep) {
                                    ForEach([0, 15, 30, 45], id: \.self) { m in
                                        Text(String(format: "%02d", m)).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 56)
                            }
                            HStack(spacing: 4) {
                                Text(l10n.triggerEndTimeLabel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $newEndHour) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d", h)).tag(h)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 56)
                                Text(":")
                                Picker("", selection: $newEndMinuteStep) {
                                    ForEach([0, 15, 30, 45], id: \.self) { m in
                                        Text(String(format: "%02d", m)).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 56)
                            }
                        }

                        Picker("", selection: $newRestorationPolicy) {
                            Text(l10n.triggerRestoreKeepApplied).tag(TriggerRestorationPolicy.keepApplied)
                            Text(l10n.triggerRestorePrevious).tag(TriggerRestorationPolicy.restorePrevious)
                        }
                        .labelsHidden()
                        .frame(width: 140)

                        Picker("", selection: $newActionChoice) {
                            let fallbackID = appState.settings.profiles.first?.id ?? UUID()
                            ForEach(ActionChoice.allCases) { choice in
                                Text(choice.label(l10n, fallbackProfileID: fallbackID)).tag(choice)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 145)

                        if newActionChoice == .switchProfile {
                            Picker("", selection: Binding(
                                get: { newTargetProfileID ?? appState.settings.profiles.first?.id ?? UUID() },
                                set: { newTargetProfileID = $0 }
                            )) {
                                ForEach(appState.settings.profiles) { p in
                                    Text(p.name).tag(p.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 130)
                        }

                        Button(l10n.addBtn) {
                            let name = newTriggerName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedBundleID = newAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedSSID = newWiFiSSID.trimmingCharacters(in: .whitespacesAndNewlines)
                            let startTotal = newStartHour * 60 + newStartMinuteStep
                            let endTotal = newEndHour * 60 + newEndMinuteStep
                            if newConditionChoice == .frontmostApp && trimmedBundleID.isEmpty {
                                return
                            }
                            if newConditionChoice == .wifiSSID && trimmedSSID.isEmpty {
                                return
                            }
                            if newConditionChoice == .timeSchedule && startTotal == endTotal {
                                return
                            }
                            let targetID = newTargetProfileID ?? appState.settings.profiles.first?.id ?? appState.settings.activeProfileId
                            let cond: TriggerCondition = switch newConditionChoice {
                            case .batteryPower: .batteryPower
                            case .acPower: .acPower
                            case .darkMode: .darkMode
                            case .lightMode: .lightMode
                            case .builtInOnly: .builtInDisplayOnly
                            case .externalDisplay: .externalDisplayConnected
                            case .microphoneActive: .microphoneActive
                            case .screenSharingActive: .screenSharingActive
                            case .frontmostApp: .frontmostApp(bundleIdentifier: trimmedBundleID, appName: newAppDisplayName)
                            case .wifiSSID: .wifiSSID(ssid: trimmedSSID)
                            case .batteryBelow: .batteryBelow(percent: newBatteryPercent)
                            case .timeSchedule: .timeSchedule(startMinutes: startTotal, endMinutes: endTotal)
                            }
                            let action: TriggerAction = switch newActionChoice {
                            case .switchProfile: .switchProfile(profileId: targetID)
                            case .revealHidden: .revealHiddenSection
                            case .collapseHidden: .collapseHiddenSection
                            case .openFloatingBar: .openFloatingBar
                            }
                            appState.settings.triggers.append(
                                AutomationTrigger(
                                    name: name.isEmpty ? l10n.triggerConditionSummary(cond) : name,
                                    isEnabled: true,
                                    condition: cond,
                                    action: action,
                                    restorationPolicy: newRestorationPolicy
                                )
                            )
                            appState.saveSettings()
                            if newConditionChoice == .wifiSSID && !appState.isWiFiLocationAuthorized {
                                appState.requestOrOpenWiFiLocationPermission()
                            }
                            newTriggerName = ""
                            newWiFiSSID = ""
                        }
                        .disabled(
                            (newConditionChoice == .frontmostApp && newAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                || (newConditionChoice == .wifiSSID && newWiFiSSID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                || (newConditionChoice == .timeSchedule && (newStartHour * 60 + newStartMinuteStep) == (newEndHour * 60 + newEndMinuteStep))
                        )
                    }

                    if newConditionChoice == .timeSchedule && (newStartHour * 60 + newStartMinuteStep) == (newEndHour * 60 + newEndMinuteStep) {
                        Label(l10n.triggerScheduleSameTimeWarning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    let hasEnabledWiFiTrigger = appState.settings.triggers.contains {
                        guard $0.isEnabled else { return false }
                        if case .wifiSSID = $0.condition { return true }
                        return false
                    }
                    if (newConditionChoice == .wifiSSID || hasEnabledWiFiTrigger) && !appState.isWiFiLocationAuthorized {
                        HStack(spacing: 10) {
                            Label(l10n.wifiLocationPermissionNotice, systemImage: "location.slash.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button(appState.isWiFiLocationDenied ? l10n.wifiLocationOpenSettingsBtn : l10n.wifiLocationAuthorizeBtn) {
                                appState.requestOrOpenWiFiLocationPermission()
                            }
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
                .onAppear {
                    let hasEnabledWiFiTrigger = appState.settings.triggers.contains {
                        guard $0.isEnabled else { return false }
                        if case .wifiSSID = $0.condition { return true }
                        return false
                    }
                    if newConditionChoice == .wifiSSID || hasEnabledWiFiTrigger {
                        appState.refreshWiFiLocationAuthorizationStatus()
                    }
                }
                .onChange(of: newConditionChoice) { _, choice in
                    if choice == .wifiSSID {
                        appState.refreshWiFiLocationAuthorizationStatus()
                    }
                }
            }
            .padding(22)
        }
    }

    private func describeAction(_ action: TriggerAction, l10n: L10n) -> String {
        switch action {
        case .switchProfile(let id):
            let name = appState.settings.profiles.first(where: { $0.id == id })?.name ?? "Profile"
            return "\(l10n.triggerActionSummary(action)): \(name)"
        default:
            return l10n.triggerActionSummary(action)
        }
    }

    private func exportConfigPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "DouhuaBar-Config.json"
        if panel.runModal() == .OK, let url = panel.url {
            appState.exportConfiguration(to: url)
        }
    }

    private func importConfigPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            appState.importConfiguration(from: url)
        }
    }
}

// MARK: - 6. Hotkeys Tab

private struct HotkeysTabView: View {
    @Bindable var appState: AppState

    var body: some View {
        let l10n = appState.l10n
        let conflictingIDs = HotkeyConflictDetector.conflictingIdentifiers(in: appState.settings)
            .union(appState.failedHotkeySlots.map { "\($0)" })
            .union(appState.failedItemHotkeyIDs.map { "item:\($0)" })

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "command",
                    color: .red,
                    title: l10n.tabHotkeys,
                    subtitle: l10n.shortcutsTitle
                )

                // Card 1: Global Keyboard Shortcuts
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(l10n.shortcutsTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(l10n.shortcutResetDefaultsBtn) {
                            appState.resetHotkeysToDefaults()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    }

                    ShortcutRecorderRow(
                        title: l10n.shortcutCommandBarTitle,
                        subtitle: l10n.shortcutCommandBarSub,
                        pressHint: l10n.pressShortcutHint,
                        disabledLabel: l10n.shortcutDisabledLabel,
                        clearTooltip: l10n.shortcutClearTooltip,
                        hasConflict: conflictingIDs.contains("commandBar"),
                        conflictHint: l10n.shortcutConflictWarning,
                        combo: Binding(
                            get: { appState.settings.commandBarHotkey },
                            set: { appState.settings.commandBarHotkey = $0; appState.saveSettings() }
                        ),
                        onBeginRecording: { appState.hotkeyManager.beginRecordingSuspension() },
                        onEndRecording: { appState.hotkeyManager.endRecordingSuspension($0) }
                    )

                    Divider().opacity(0.3)

                    ShortcutRecorderRow(
                        title: l10n.shortcutToggleHiddenTitle,
                        subtitle: l10n.shortcutToggleHiddenSub,
                        pressHint: l10n.pressShortcutHint,
                        disabledLabel: l10n.shortcutDisabledLabel,
                        clearTooltip: l10n.shortcutClearTooltip,
                        hasConflict: conflictingIDs.contains("toggleHidden"),
                        conflictHint: l10n.shortcutConflictWarning,
                        combo: Binding(
                            get: { appState.settings.toggleHiddenHotkey },
                            set: { appState.settings.toggleHiddenHotkey = $0; appState.saveSettings() }
                        ),
                        onBeginRecording: { appState.hotkeyManager.beginRecordingSuspension() },
                        onEndRecording: { appState.hotkeyManager.endRecordingSuspension($0) }
                    )

                    Divider().opacity(0.3)

                    ShortcutRecorderRow(
                        title: l10n.shortcutFloatingBarTitle,
                        subtitle: l10n.shortcutFloatingBarSub,
                        pressHint: l10n.pressShortcutHint,
                        disabledLabel: l10n.shortcutDisabledLabel,
                        clearTooltip: l10n.shortcutClearTooltip,
                        hasConflict: conflictingIDs.contains("toggleFloatingBar"),
                        conflictHint: l10n.shortcutConflictWarning,
                        combo: Binding(
                            get: { appState.settings.toggleFloatingBarHotkey },
                            set: { appState.settings.toggleFloatingBarHotkey = $0; appState.saveSettings() }
                        ),
                        onBeginRecording: { appState.hotkeyManager.beginRecordingSuspension() },
                        onEndRecording: { appState.hotkeyManager.endRecordingSuspension($0) }
                    )

                    Divider().opacity(0.3)

                    ShortcutRecorderRow(
                        title: l10n.shortcutToggleOrganizeTitle,
                        subtitle: l10n.shortcutToggleOrganizeSub,
                        pressHint: l10n.pressShortcutHint,
                        disabledLabel: l10n.shortcutDisabledLabel,
                        clearTooltip: l10n.shortcutClearTooltip,
                        hasConflict: conflictingIDs.contains("toggleOrganize"),
                        conflictHint: l10n.shortcutConflictWarning,
                        combo: Binding(
                            get: { appState.settings.toggleOrganizeHotkey },
                            set: { appState.settings.toggleOrganizeHotkey = $0; appState.saveSettings() }
                        ),
                        onBeginRecording: { appState.hotkeyManager.beginRecordingSuspension() },
                        onEndRecording: { appState.hotkeyManager.endRecordingSuspension($0) }
                    )

                    Divider().opacity(0.3)

                    ShortcutRecorderRow(
                        title: l10n.shortcutToggleFocusModeTitle,
                        subtitle: l10n.shortcutToggleFocusModeSub,
                        pressHint: l10n.pressShortcutHint,
                        disabledLabel: l10n.shortcutDisabledLabel,
                        clearTooltip: l10n.shortcutClearTooltip,
                        hasConflict: conflictingIDs.contains("toggleFocusMode"),
                        conflictHint: l10n.shortcutConflictWarning,
                        combo: Binding(
                            get: { appState.settings.toggleFocusModeHotkey },
                            set: { appState.settings.toggleFocusModeHotkey = $0; appState.saveSettings() }
                        ),
                        onBeginRecording: { appState.hotkeyManager.beginRecordingSuspension() },
                        onEndRecording: { appState.hotkeyManager.endRecordingSuspension($0) }
                    )
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                // Card 2: Menu Bar Quick-Hide & Mouse Shortcuts
                VStack(alignment: .leading, spacing: 14) {
                    Text(l10n.menuBarMouseShortcutsTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.menuBarQuickHideGestureTitle)
                                .font(.system(size: 13.5, weight: .medium))
                            Text(l10n.menuBarQuickHideGestureSub)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { appState.settings.menuBarQuickHideGesture },
                            set: { appState.settings.menuBarQuickHideGesture = $0; appState.saveSettings() }
                        )) {
                            ForEach(MenuBarQuickHideModifier.allCases) { option in
                                Text(l10n.quickHideModifierLabel(option)).tag(option)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                    }

                    Divider().opacity(0.3)

                    Text(l10n.builtInShortcutsTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    BuiltInShortcutInfoRow(
                        title: l10n.builtInToggleOrganizeTitle,
                        badge: l10n.builtInToggleOrganizeBadge
                    )
                    BuiltInShortcutInfoRow(
                        title: l10n.builtInQuickManageMenuTitle,
                        badge: l10n.builtInQuickManageMenuBadge
                    )
                    BuiltInShortcutInfoRow(
                        title: l10n.builtInNativeReorderTitle,
                        badge: l10n.builtInNativeReorderBadge
                    )
                    BuiltInShortcutInfoRow(
                        title: l10n.builtInFloatingRightClickTitle,
                        badge: l10n.builtInFloatingRightClickBadge
                    )
                    BuiltInShortcutInfoRow(
                        title: l10n.builtInFloatingManageTitle,
                        badge: l10n.builtInFloatingManageBadge
                    )
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                // Card 3: Per-Item Direct Global Hotkeys
                let thirdPartyItems = appState.items
                    .filter { !$0.isSystemItem }
                    .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
                if !thirdPartyItems.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(l10n.perItemHotkeysTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(l10n.perItemHotkeysDesc)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        ForEach(thirdPartyItems) { item in
                            let cid = item.key.canonicalID
                            let iconImg = appState.icon(for: item)
                            HStack(spacing: 10) {
                                Image(nsImage: iconImg)
                                    .resizable()
                                    .renderingMode(iconImg.isTemplate ? .template : .original)
                                    .aspectRatio(contentMode: .fit)
                                    .foregroundStyle(.primary)
                                    .frame(width: 18, height: 18)
                                ShortcutRecorderRow(
                                    title: item.displayName,
                                    subtitle: item.ownerName,
                                    pressHint: l10n.perItemHotkeyRecordHint,
                                    disabledLabel: l10n.shortcutDisabledLabel,
                                    clearTooltip: l10n.shortcutClearTooltip,
                                    hasConflict: conflictingIDs.contains("item:\(cid)"),
                                    conflictHint: l10n.shortcutConflictWarning,
                                    combo: Binding(
                                        get: { appState.settings.perItemHotkeys[cid] ?? .disabled },
                                        set: { combo in
                                            if combo.isDisabled {
                                                appState.settings.perItemHotkeys.removeValue(forKey: cid)
                                            } else {
                                                appState.settings.perItemHotkeys[cid] = combo
                                            }
                                            appState.saveSettings()
                                        }
                                    ),
                                    onBeginRecording: { appState.hotkeyManager.beginRecordingSuspension() },
                                    onEndRecording: { appState.hotkeyManager.endRecordingSuspension($0) }
                                )
                            }
                        }
                    }
                    .padding(16)
                    .douhuaGlass(cornerRadius: 14)
                }
            }
            .padding(22)
        }
    }
}

private struct BuiltInShortcutInfoRow: View {
    let title: String
    let badge: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
            Spacer()
            Text(badge)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

private struct ShortcutRecorderRow: View {
    let title: String
    let subtitle: String
    let pressHint: String
    let disabledLabel: String
    let clearTooltip: String
    let hasConflict: Bool
    let conflictHint: String
    @Binding var combo: ShortcutKeyCombo
    var onBeginRecording: (() -> UUID)? = nil
    var onEndRecording: ((UUID) -> Void)? = nil
    @State private var isRecording: Bool = false
    @State private var localMonitor: Any?
    @State private var suspensionToken: UUID?
    @State private var lastMouseStoppedAt: Date = .distantPast

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if hasConflict {
                    Label(conflictHint, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            Button {
                if isRecording {
                    stopRecording()
                } else if Date().timeIntervalSince(lastMouseStoppedAt) >= 0.15 {
                    startRecording()
                }
            } label: {
                Text(isRecording ? pressHint : (combo.isDisabled ? disabledLabel : combo.displayString))
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(combo.isDisabled && !isRecording ? .secondary : .primary)
                    .frame(minWidth: 126)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : (hasConflict ? .orange : .secondary))

            Button {
                stopRecording()
                combo = .disabled
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(combo.isDisabled ? .quaternary : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(combo.isDisabled)
            .help(clearTooltip)
        }
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if isRecording { stopRecording() }
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        suspensionToken = onBeginRecording?()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                lastMouseStoppedAt = Date()
                stopRecording()
                return event
            }
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 {
                combo = .disabled
                stopRecording()
                return nil
            }
            var carbonMods: UInt32 = 0
            let flags = event.modifierFlags
            if flags.contains(.command) { carbonMods |= 256 }
            if flags.contains(.shift) { carbonMods |= 512 }
            if flags.contains(.option) { carbonMods |= 2048 }
            if flags.contains(.control) { carbonMods |= 4096 }
            let functionKeyCodes: Set<UInt16> = [
                122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
                103, 111, 105, 107, 113, 106, 64, 79, 80, 90
            ]
            let hasPrimaryModifier = (carbonMods & (256 | 2048 | 4096)) != 0
            guard hasPrimaryModifier || functionKeyCodes.contains(event.keyCode) else { return nil }
            combo = ShortcutKeyCombo(keyCode: UInt32(event.keyCode), carbonModifiers: carbonMods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let token = suspensionToken {
            suspensionToken = nil
            onEndRecording?(token)
        }
    }
}

// MARK: - 7. Process Hygiene Tab

private struct ProcessHygieneTabView: View {
    var appState: AppState

    var body: some View {
        let l10n = appState.l10n
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "gauge.with.dots.needle.33percent",
                    color: .mint,
                    title: l10n.tabHygiene,
                    subtitle: l10n.hygieneSubtitle
                )

                HStack {
                    Spacer()
                    Button {
                        appState.refreshHygieneMetrics()
                    } label: {
                        Label(l10n.refreshBtn, systemImage: "arrow.clockwise")
                    }
                }

                VStack(spacing: 10) {
                    if appState.hygieneMetrics.isEmpty {
                        Text("—")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    } else {
                        ForEach(appState.hygieneMetrics) { proc in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(proc.appName)
                                            .font(.system(size: 13.5, weight: .semibold))
                                        if proc.isHeavyIdleCandidate {
                                            Text(l10n.hygieneHeavyBadge)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.14), in: Capsule())
                                        }
                                    }
                                    Text("\(proc.bundleIdentifier) · PID \(proc.pid) · \(String(format: "%.1fs CPU", proc.cpuSeconds))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Text(String(format: "%.1f MB", proc.memoryMB))
                                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(proc.memoryMB >= 200 ? .orange : .primary)

                                Button(l10n.quitAppBtn) {
                                    appState.confirmAndQuitMenuBarApp(
                                        pid: proc.pid,
                                        bundleIdentifier: proc.bundleIdentifier,
                                        appName: proc.appName
                                    )
                                }
                                .controlSize(.small)
                            }
                            .padding(.vertical, 4)
                            Divider().opacity(0.25)
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
            }
            .padding(22)
        }
        .onAppear {
            appState.refreshHygieneMetrics()
        }
    }
}

// MARK: - 8. Douhua Toppings Tab (0-memory when disabled)

private struct ToppingsTabView: View {
    @Bindable var appState: AppState
    @State private var isDropTargeted = false

    var body: some View {
        let l10n = appState.l10n
        let bowlEnabled = appState.settings.enabledToppings.contains(.fileDropBowl)
        let agentEnabled = appState.settings.enabledToppings.contains(.aiAgentHub)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "sparkles",
                    color: .cyan,
                    title: l10n.tabToppings,
                    subtitle: l10n.toppingsSubtitle
                )

                HStack {
                    Label(l10n.notchIslandToggle, systemImage: "macwindow.badge.plus")
                        .font(.system(size: 13.5, weight: .medium))
                    Spacer()
                    Toggle("", isOn: $appState.settings.showNotchIsland)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: appState.settings.showNotchIsland) { _, _ in
                            appState.saveSettings()
                        }
                }
                .padding(14)
                .douhuaGlass(cornerRadius: 16)

                // Live Notification Sound Customization Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(l10n.toppingSoundTitle, systemImage: "bell.badge.waveform.fill")
                                .font(.headline)
                            Text(l10n.toppingSoundDesc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            appState.playToppingNotificationSound()
                        } label: {
                            Label(l10n.previewSoundBtn, systemImage: "speaker.wave.2.fill")
                        }
                        .douhuaGlassButton()
                        .controlSize(.small)
                        .disabled(appState.settings.toppingSoundMode == .silent)
                    }

                    Picker("", selection: $appState.settings.toppingSoundMode) {
                        Text(l10n.soundModeSystem).tag(ToppingSoundMode.system)
                        Text(l10n.soundModeCustom).tag(ToppingSoundMode.customFile)
                        Text(l10n.soundModeSilent).tag(ToppingSoundMode.silent)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: appState.settings.toppingSoundMode) { _, newMode in
                        appState.saveSettings()
                        if newMode != .silent {
                            appState.playToppingNotificationSound()
                        }
                    }

                    if appState.settings.toppingSoundMode == .system {
                        HStack(spacing: 12) {
                            Text(l10n.systemSoundLabel)
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(width: 90, alignment: .leading)
                            Picker("", selection: $appState.settings.toppingSystemSoundName) {
                                ForEach(ToppingsService.availableSystemSounds, id: \.self) { soundName in
                                    Text(soundName).tag(soundName)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 220)
                            .onChange(of: appState.settings.toppingSystemSoundName) { _, _ in
                                appState.saveSettings()
                                appState.playToppingNotificationSound()
                            }
                            Spacer()
                        }
                    } else if appState.settings.toppingSoundMode == .customFile {
                        HStack(spacing: 10) {
                            Image(systemName: "music.note")
                                .foregroundStyle(.cyan)
                            Text(
                                appState.settings.toppingCustomSoundPath.isEmpty
                                    ? l10n.noCustomAudioSelected
                                    : URL(fileURLWithPath: appState.settings.toppingCustomSoundPath).lastPathComponent
                            )
                            .font(.system(size: 12))
                            .foregroundStyle(appState.settings.toppingCustomSoundPath.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                            Spacer()

                            if !appState.settings.toppingCustomSoundPath.isEmpty {
                                Button(l10n.clearHistoryBtn) {
                                    appState.settings.toppingCustomSoundPath = ""
                                    appState.saveSettings()
                                }
                                .douhuaGlassButton()
                                .controlSize(.small)
                            }

                            Button(l10n.chooseAudioFileBtn) {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.audio]
                                panel.canChooseFiles = true
                                panel.canChooseDirectories = false
                                panel.allowsMultipleSelection = false
                                if panel.runModal() == .OK, let url = panel.url {
                                    appState.settings.toppingCustomSoundPath = url.path
                                    appState.saveSettings()
                                    appState.playToppingNotificationSound()
                                }
                            }
                            .douhuaGlassButton(prominent: true)
                            .controlSize(.small)
                        }
                    }

                    if appState.settings.toppingSoundMode != .silent {
                        HStack(spacing: 12) {
                            Text("\(l10n.soundVolumeLabel): \(Int(appState.settings.toppingSoundVolume * 100))%")
                                .font(.system(size: 12.5))
                                .frame(width: 110, alignment: .leading)
                            Slider(value: $appState.settings.toppingSoundVolume, in: 0.1...1.0, step: 0.05)
                                .onChange(of: appState.settings.toppingSoundVolume) { _, _ in
                                    appState.scheduleSave()
                                }
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 16)

                // AI Agent & Dev Ports Topping (0 overhead when off)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(l10n.toppingAIAgentTitle).font(.headline)
                            Text(l10n.toppingAIAgentDesc).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { agentEnabled },
                            set: {
                                appState.toggleTopping(.aiAgentHub, enabled: $0)
                                if $0 { appState.toppingsService.refreshDevPorts() }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    if agentEnabled {
                        Divider().opacity(0.3)
                        HStack(spacing: 8) {
                            Text(l10n.activeAIAgentsHeader).font(.subheadline.weight(.medium))
                            Spacer()
                            Button(l10n.sendTestNotificationBtn) {
                                appState.toppingsService.sendTestLiveNotification()
                            }
                            .douhuaGlassButton(prominent: true)
                            .controlSize(.small)

                            Button(l10n.copyNotifyCLIBtn) {
                                appState.toppingsService.copyCLINotifySnippet()
                                appState.statusBannerMessage = l10n.copiedCLIBanner
                            }
                            .douhuaGlassButton()
                            .controlSize(.small)

                            if appState.toppingsService.hasDismissibleNotifications {
                                Button(l10n.clearAllNotificationsBtn) {
                                    appState.toppingsService.clearAllNotifications()
                                }
                                .douhuaGlassButton()
                                .controlSize(.small)
                            }

                            Button(l10n.refreshBtn) {
                                appState.toppingsService.refreshDevPorts(force: true)
                            }
                            .douhuaGlassButton()
                            .controlSize(.small)
                        }

                        if appState.toppingsService.agentEntries.isEmpty {
                            Text(l10n.noActiveAIAgentsHint)
                                .foregroundStyle(.secondary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(appState.toppingsService.agentEntries.prefix(6)) { agent in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(agent.state == "approval" ? Color.orange : Color.green)
                                        .frame(width: 7, height: 7)
                                    Text(agent.source)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.cyan)
                                    Text(agent.title)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button("↗") {
                                        appState.toppingsService.focusTerminal(bundleID: agent.focusBundle)
                                    }
                                    .douhuaGlassButton()
                                    .controlSize(.mini)
                                    Button {
                                        appState.toppingsService.dismissAgentStatus(id: agent.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.mini)
                                    .help(l10n.dismissBtn)
                                }
                            }
                        }

                        Divider().opacity(0.25)

                        Text(l10n.devPortsHeader).font(.subheadline.weight(.medium))

                        if appState.toppingsService.devPorts.isEmpty {
                            Text(l10n.noActiveDevPortsHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(appState.toppingsService.devPorts.prefix(8)) { port in
                                HStack(spacing: 10) {
                                    Text(":\(String(port.port))")
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.green)
                                    Text("\(port.processName) (PID \(String(port.pid)))")
                                        .font(.system(size: 12))
                                    Spacer()
                                    if ToppingsService.isSafeHTTPBrowserPort(port: port.port, processName: port.processName) {
                                        Button(l10n.openInBrowserBtn) {
                                            appState.toppingsService.openPortInBrowser(port.port, processName: port.processName)
                                        }
                                        .controlSize(.mini)
                                    }
                                    Button(l10n.killPortBtn) {
                                        appState.toppingsService.confirmAndReleasePort(port, l10n: l10n)
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
                .onAppear {
                    if agentEnabled { appState.toppingsService.refreshDevPorts(force: false) }
                }

                // File Drop Bowl Topping
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(l10n.toppingFileBowlTitle).font(.headline)
                            Text(l10n.toppingFileBowlDesc).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { bowlEnabled },
                            set: { appState.toggleTopping(.fileDropBowl, enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    if bowlEnabled {
                        Divider().opacity(0.3)
                        HStack {
                            Button(l10n.addFilesBtn) {
                                let panel = NSOpenPanel()
                                panel.allowsMultipleSelection = true
                                panel.canChooseDirectories = true
                                if panel.runModal() == .OK {
                                    appState.toppingsService.stageFileURLs(panel.urls)
                                }
                            }
                            .controlSize(.small)
                            Spacer()
                            Button(l10n.clearHistoryBtn) {
                                appState.toppingsService.stagedFiles.removeAll()
                            }
                            .controlSize(.small)
                        }

                        VStack(spacing: 8) {
                            if appState.toppingsService.stagedFiles.isEmpty {
                                Text(l10n.dropHereHint)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 56)
                            } else {
                                ForEach(appState.toppingsService.stagedFiles, id: \.self) { fileURL in
                                    HStack {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: fileURL.path))
                                            .resizable()
                                            .frame(width: 20, height: 20)
                                        Text(fileURL.lastPathComponent)
                                            .font(.system(size: 12.5))
                                            .lineLimit(1)
                                        Spacer()
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                                        } label: {
                                            Image(systemName: "folder")
                                        }
                                        .buttonStyle(.borderless)
                                        Button(role: .destructive) {
                                            appState.toppingsService.removeStagedFile(fileURL)
                                        } label: {
                                            Image(systemName: "xmark.circle")
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    .draggable(fileURL)
                                }
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        )
                        .dropDestination(for: URL.self) { urls, _ in
                            appState.toppingsService.stageFileURLs(urls)
                            return true
                        } isTargeted: { targeted in
                            isDropTargeted = targeted
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
            }
            .padding(22)
        }
        .onAppear {
            appState.toppingsService.setToppingsUIVisible(true, source: "settingsTab")
        }
        .onDisappear {
            appState.toppingsService.setToppingsUIVisible(false, source: "settingsTab")
        }
    }
}

// MARK: - 9. Permissions & Recovery Tab

private struct PrivacyRecoveryTabView: View {
    @Bindable var appState: AppState

    var body: some View {
        let l10n = appState.l10n
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "hand.raised.fill",
                    color: .blue,
                    title: l10n.tabPrivacy,
                    subtitle: l10n.onboardingPermsSub,
                    customNSImage: SystemSettingsIconProvider.privacyAndSecurityIcon
                )

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.accessibilityCardTitle, systemImage: "accessibility")
                            .font(.headline)
                        Spacer()
                        StatusBadge(
                            granted: appState.isAccessibilityGranted,
                            grantedText: l10n.grantedLabel,
                            deniedText: l10n.notGrantedLabel
                        )
                    }
                    Text(l10n.accessibilityCardDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(l10n.openPermissionHUDBtn) {
                            appState.requestAccessibilityWithHUD()
                        }
                        .buttonStyle(.borderedProminent)

                        Button(l10n.openSystemSettingsBtn) {
                            appState.catalogService.openAccessibilitySettings()
                        }
                        Button(l10n.refreshStatusBtn) {
                            appState.refreshPermissions()
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.screenRecordingCardTitle, systemImage: "camera.viewfinder")
                            .font(.headline)
                        Spacer()
                        StatusBadge(
                            granted: appState.isScreenRecordingGranted,
                            grantedText: l10n.grantedLabel,
                            deniedText: l10n.optionalNotGrantedLabel
                        )
                    }
                    Text(l10n.screenRecordingCardDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle(l10n.enableSnapshotsToggle, isOn: $appState.settings.enableScreenCaptureSnapshots)
                        .onChange(of: appState.settings.enableScreenCaptureSnapshots) { _, enabled in
                            appState.saveSettings()
                            if enabled && !appState.isScreenRecordingGranted {
                                appState.requestScreenRecordingWithHUD()
                            }
                        }

                    HStack {
                        Button(l10n.openPermissionHUDBtn) {
                            appState.requestScreenRecordingWithHUD()
                        }
                        .buttonStyle(.borderedProminent)

                        Button(l10n.openSystemSettingsBtn) {
                            appState.catalogService.openScreenRecordingSettings()
                        }
                        Button(l10n.recapturePreviewsBtn) {
                            Task { await appState.recaptureAllMenuBarGlyphs() }
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.menuBarPlistAccessTitle, systemImage: "doc.badge.gearshape")
                            .font(.headline)
                        Spacer()
                        StatusBadge(
                            granted: appState.hasMenuBarPlistAccess,
                            grantedText: l10n.grantedLabel,
                            deniedText: l10n.optionalNotGrantedLabel
                        )
                    }
                    Text(l10n.menuBarPlistAccessDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(l10n.grantPlistBookmarkBtn) {
                            appState.requestMenuBarPlistAccess(attachedTo: NSApp.keyWindow)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(l10n.openSystemMenuBarSettingsBtn) {
                            appState.systemMenuBarPrefs.openSystemMenuBarSettings()
                        }
                        Spacer()
                        Text("Disabled: \(appState.disabledSystemItems.count) · Plist Pos: \(appState.trailingPreferredPositionsCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(l10n.controlCenterPlistAccessTitle, systemImage: "slider.horizontal.below.square.and.square.filled")
                            .font(.headline)
                        Spacer()
                        StatusBadge(
                            granted: appState.hasControlCenterPlistAccess,
                            grantedText: l10n.grantedLabel,
                            deniedText: l10n.optionalNotGrantedLabel
                        )
                    }
                    Text(l10n.controlCenterPlistAccessDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(l10n.grantPlistBookmarkBtn) {
                            appState.requestControlCenterPlistAccess(attachedTo: NSApp.keyWindow, switchEngineOnGrant: true)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(l10n.openSystemMenuBarSettingsBtn) {
                            appState.systemMenuBarPrefs.openSystemMenuBarSettings()
                        }
                        Spacer()
                        if appState.isControlCenterHidingActive {
                            Text(l10n.controlCenterHidingActiveStatus(appState.controlCenterConcealedCount))
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)

                // Rolling 15 Snapshots, Dotfiles & Migration
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l10n.snapshotsHeader).font(.headline)
                        Spacer()
                        Button(l10n.createSnapshotBtn) {
                            appState.saveManualSnapshot()
                        }
                        .controlSize(.small)
                    }

                    Toggle(l10n.dotfilesSyncToggle, isOn: $appState.settings.dotfilesSyncEnabled)
                        .onChange(of: appState.settings.dotfilesSyncEnabled) { _, _ in
                            appState.saveSettings()
                        }

                    ForEach(appState.snapshots.prefix(6)) { snap in
                        HStack {
                            Text(snap.filename)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                            Spacer()
                            Button(l10n.restoreSnapshotBtn) {
                                appState.restoreSnapshot(snap)
                            }
                            .controlSize(.mini)
                        }
                    }

                    Divider().opacity(0.3)

                    Text(l10n.migrationHeader).font(.subheadline.weight(.medium))
                    HStack(spacing: 10) {
                        Button(l10n.importIceBtn) {
                            importExternalPlist(defaultName: "com.jordanbaird.Ice.plist")
                        }
                        Button(l10n.importBartenderBtn) {
                            importExternalPlist(defaultName: "com.surteesstudios.Bartender.plist")
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
                .onAppear {
                    appState.refreshSnapshots()
                }

                VStack(alignment: .leading, spacing: 10) {
                    let diagStatus = appState.diagnosticCaptureStatus
                    HStack {
                        Label(l10n.diagCaptureCardTitle, systemImage: "ladybug.fill")
                            .font(.headline)
                        Spacer()
                        StatusBadge(
                            granted: diagStatus.isEnabled,
                            grantedText: l10n.diagStatusRecording(diagStatus.sessionEventCount, formatBytes(diagStatus.diskBytes)),
                            deniedText: l10n.diagStatusIdle
                        )
                    }
                    Text(l10n.diagCaptureCardDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle(
                        l10n.diagCaptureToggle,
                        isOn: Binding(
                            get: { appState.settings.diagnosticCaptureEnabled },
                            set: { appState.setDiagnosticCaptureEnabled($0) }
                        )
                    )

                    Toggle(
                        l10n.diagIncludeRawTitlesToggle,
                        isOn: $appState.includeRawMenuTitlesInDiagnostics
                    )

                    if let banner = appState.statusBannerMessage, !banner.isEmpty {
                        Text(banner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            exportDiagnosticsPanel()
                        } label: {
                            Label(
                                appState.isExportingDiagnostics ? l10n.diagExportingBtn : l10n.diagExportZipBtn,
                                systemImage: "square.and.arrow.up"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.isExportingDiagnostics)

                        Button(l10n.diagOpenLogsDirBtn) {
                            appState.openDiagnosticLogsDirectory()
                        }
                        Button(l10n.diagClearLogsBtn) {
                            appState.clearDiagnosticLogs()
                        }
                        .disabled(diagStatus.sessionEventCount == 0 && diagStatus.diskBytes == 0)
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
                .onAppear {
                    appState.refreshDiagnosticCaptureStatus()
                }
                .task(id: appState.settings.diagnosticCaptureEnabled) {
                    guard appState.settings.diagnosticCaptureEnabled else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { break }
                        appState.refreshDiagnosticCaptureStatus()
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(l10n.diagnosticsTitle).font(.headline)
                    LabeledContent("Items", value: "\(appState.items.count) (\(count(.alwaysShown)) / \(count(.hidden)) / \(count(.alwaysHidden)))")
                    LabeledContent(l10n.profilesTitle, value: appState.settings.activeProfile.name)
                    LabeledContent("Context", value: "\(appState.currentSystemContext.isOnBattery ? "Battery" : "AC") · \(appState.currentSystemContext.isDarkMode ? "Dark" : "Light") · \(appState.currentSystemContext.screenCount) Screen(s)")

                    Divider().opacity(0.3)

                    HStack(spacing: 10) {
                        Button(l10n.resetVisibilityBtn) {
                            appState.resetMenuBarVisibility()
                        }
                        Button(l10n.restartControlCenterBtn) {
                            appState.restartControlCenter()
                        }
                        Button(l10n.relaunchOnboardingBtn) {
                            appState.onRequestOpenOnboarding?()
                        }
                        Spacer()
                        Button(role: .destructive) {
                            appState.requestExplicitQuit()
                        } label: {
                            Label(l10n.quitAppCompletelyBtn, systemImage: "power")
                        }
                        .douhuaGlassButton(prominent: true)
                        .tint(.red)
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 14)
            }
            .padding(22)
        }
    }

    private func count(_ sec: MenuBarSection) -> Int {
        appState.items.filter { $0.section == sec }.count
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func exportDiagnosticsPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        let defaultURL = DiagnosticService.defaultExportZipURL(logsDirectoryURL: DiagnosticRecorder.shared.logsDirectoryURL)
        panel.nameFieldStringValue = defaultURL.lastPathComponent
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            let result = await appState.exportDiagnosticBundle(to: url)
            if case .success(let exportedURL) = result {
                NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
            }
        }
    }

    private func importExternalPlist(defaultName: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences", isDirectory: true)
        panel.nameFieldStringValue = defaultName
        if panel.runModal() == .OK, let url = panel.url {
            appState.importExternalOrganizerPlist(at: url)
        }
    }
}

// MARK: - 10. About & Open Source Licenses Tab

private struct AboutLicensesTabView: View {
    var appState: AppState
    @State private var showFullGPLNotice = false

    private let gpl3NoticeText = """
    Ice — Powerful menu bar manager for macOS
    Copyright (C) Jordan Baird (https://github.com/jordanbaird/Ice)

    Licensed under the GNU General Public License, Version 3 (GPL-3.0).

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
    GNU General Public License for more details.

    Full license text: https://www.gnu.org/licenses/gpl-3.0.html
    """

    var body: some View {
        let l10n = appState.l10n
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.3"

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TabHeroHeader(
                    icon: "info.circle.fill",
                    color: .blue,
                    title: l10n.tabAbout,
                    subtitle: l10n.aboutSubtitle
                )

                // App & Author Card
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 60, height: 60)
                            .shadow(color: .black.opacity(0.22), radius: 8, y: 4)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(l10n.appName)
                                    .font(.system(size: 18, weight: .bold))
                                Text("v\(version)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .douhuaGlassCapsule(clear: true)
                            }
                            Text(l10n.tagline)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Button {
                                if let repoURL = URL(string: "https://github.com/Akinau/Douhua-Bar") {
                                    NSWorkspace.shared.open(repoURL.appendingPathComponent("releases"))
                                }
                            } label: {
                                Label(l10n.aboutCheckForUpdatesBtn, systemImage: "arrow.down.circle")
                            }
                            .douhuaGlassButton(prominent: true)
                            .help(l10n.aboutReleasesTooltip)

                            Button {
                                if let url = URL(string: "https://github.com/Akinau/Douhua-Bar") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label(l10n.aboutProjectRepoBtn, systemImage: "arrow.up.right")
                            }
                            .douhuaGlassButton()
                            .help("https://github.com/Akinau/Douhua-Bar")
                        }
                    }
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 16)

                // Open Source Acknowledgments & Licenses Card (Ice / GPL-3.0)
                VStack(alignment: .leading, spacing: 14) {
                    Label(l10n.aboutOpenSourceTitle, systemImage: "doc.text.magnifyingglass")
                        .font(.headline)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text("Ice")
                                        .font(.system(size: 15, weight: .bold))
                                    Text("GNU GPL-3.0")
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.blue)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.14), in: Capsule())
                                }
                                Text("Copyright © Jordan Baird · github.com/jordanbaird/Ice")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        Text(l10n.aboutIceDesc)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 10) {
                            Button {
                                if let url = URL(string: "https://github.com/jordanbaird/Ice") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label(l10n.aboutViewRepoBtn, systemImage: "link")
                            }
                            .douhuaGlassButton()
                            .controlSize(.small)

                            Button {
                                if let url = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label(l10n.aboutViewLicenseBtn, systemImage: "doc.plaintext")
                            }
                            .douhuaGlassButton()
                            .controlSize(.small)
                        }

                        DisclosureGroup(l10n.aboutShowFullLicenseToggle, isExpanded: $showFullGPLNotice) {
                            Text(gpl3NoticeText)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .padding(.top, 6)
                        }
                        .font(.system(size: 12, weight: .medium))
                    }
                    .padding(14)
                    .douhuaGlass(cornerRadius: 12, clear: true)
                }
                .padding(16)
                .douhuaGlass(cornerRadius: 16)
            }
            .padding(22)
        }
    }
}

private struct StatusBadge: View {
    let granted: Bool
    let grantedText: String
    let deniedText: String

    var body: some View {
        Text(granted ? grantedText : deniedText)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(granted ? .green : .orange)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background((granted ? Color.green : Color.orange).opacity(0.14), in: Capsule())
    }
}

private extension Color {
    func toHexString() -> String? {
        guard let cg = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(cg.redComponent * 255))
        let g = Int(round(cg.greenComponent * 255))
        let b = Int(round(cg.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
