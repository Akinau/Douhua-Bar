import AppKit
import SwiftUI
import DouhuaBarCore

/// 4-step Bartender 7 inspired macOS 27 Liquid Glass welcome & permissions wizard.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var appState: AppState?

    init(appState: AppState) {
        self.appState = appState
    }

    func show() {
        guard let appState else { return }
        appState.setOnboardingWindowOpen(true)

        if let window {
            window.title = "Douhua Bar"
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            return
        }

        let initialStep = (appState.settings.hasCompletedOnboarding && !appState.isAccessibilityGranted) ? 3 : 0
        let rootView = OnboardingWizardView(
            appState: appState,
            initialStep: initialStep,
            hostWindowProvider: { [weak self] in self?.window },
            onCompleted: { [weak self] in
                appState.settings.hasCompletedOnboarding = true
                appState.saveSettings()
                if appState.settings.startCollapsedOnLaunch {
                    appState.setDisplayMode(.collapsed)
                }
                appState.setSettingsWindowOpen(true)
                self?.window?.close()
                appState.onRequestOpenSettings?()
            }
        )
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(contentViewController: hosting)
        win.title = "Douhua Bar"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.setContentSize(NSSize(width: 780, height: 560))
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
        appState?.setOnboardingWindowOpen(false)
    }

    func closeWindow() {
        window?.close()
        appState?.setOnboardingWindowOpen(false)
    }
}

private struct OnboardingWizardView: View {
    @Bindable var appState: AppState
    var initialStep: Int = 0
    var hostWindowProvider: () -> NSWindow?
    var onCompleted: () -> Void

    @State private var step: Int = 0
    @State private var permPollTask: Task<Void, Never>?

    init(
        appState: AppState,
        initialStep: Int = 0,
        hostWindowProvider: @escaping () -> NSWindow? = { nil },
        onCompleted: @escaping () -> Void
    ) {
        self.appState = appState
        self.initialStep = initialStep
        self.hostWindowProvider = hostWindowProvider
        self.onCompleted = onCompleted
        self._step = State(initialValue: initialStep)
    }

    var body: some View {
        let l10n = appState.l10n
        VStack(spacing: 0) {
            // Top Language Pill & Progress Dots
            HStack {
                if step > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                    } label: {
                        Label(l10n.onboardingBack, systemImage: "chevron.left")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                }

                Spacer()

                if step > 0 {
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { idx in
                            Capsule()
                                .fill(idx == step ? Color.primary : Color.primary.opacity(0.24))
                                .frame(width: idx == step ? 24 : 7, height: 6)
                                .animation(.spring(duration: 0.25), value: step)
                        }
                    }
                }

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
                .controlSize(.small)
                .frame(width: 145)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)

            Group {
                switch step {
                case 0:
                    welcomeStep(l10n: l10n)
                case 1:
                    featuresStep(l10n: l10n)
                case 2:
                    layoutModeStep(l10n: l10n)
                default:
                    permissionsStep(l10n: l10n)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 36)
            .padding(.bottom, 24)
        }
        .frame(width: 780, height: 560)
        .background(
            ZStack {
                NativeWindowBackdropView(material: .underWindowBackground)
                LinearGradient(
                    colors: [
                        Color.accentColor.opacity(0.08),
                        Color.clear,
                        Color.purple.opacity(0.07)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        )
    }

    private func welcomeStep(l10n: L10n) -> some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    .frame(width: 240, height: 240)
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    .frame(width: 168, height: 168)

                Group {
                    Image(systemName: "wifi").offset(x: 78, y: -14)
                    Image(systemName: "battery.100percent").offset(x: 12, y: 74)
                    Image(systemName: "speaker.wave.2.fill").offset(x: -76, y: 18)
                    Image(systemName: "moon.fill").offset(x: -112, y: -32)
                    Image(systemName: "magnifyingglass").offset(x: 92, y: 66)
                    Image(systemName: "keyboard").offset(x: -90, y: -74)
                    Image(systemName: "clock").offset(x: 16, y: -88)
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.65))

                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 94, height: 94)
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
            }

            VStack(spacing: 8) {
                Text(l10n.appName)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text(l10n.tagline)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { step = 1 }
            } label: {
                Text(l10n.onboardingWelcomeCTA)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .douhuaGlassButton(prominent: true)
            .controlSize(.large)
        }
    }

    private func featuresStep(l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.onboardingFeaturesTitle)
                    .font(.system(size: 24, weight: .bold))
                Text(l10n.onboardingFeaturesSub)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 10)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                featureCard(icon: "rectangle.topthird.inset.filled", color: .blue, title: l10n.tabDouhuaBar, desc: l10n.douhuaBarSubtitle)
                featureCard(icon: "macwindow", color: .indigo, title: l10n.liveMenuBarPreviewTitle, desc: l10n.menuBarTabSubtitle)
                featureCard(icon: "paintbrush.fill", color: .pink, title: l10n.tabStyling, desc: l10n.stylingSubtitle)
                featureCard(icon: "bolt.fill", color: .orange, title: l10n.tabAutomation, desc: l10n.triggersTitle)
                featureCard(icon: "eye.slash.fill", color: .purple, title: l10n.sectionTitle(.hidden), desc: l10n.sectionSubtitle(.hidden))
                featureCard(icon: "command", color: .teal, title: "Command Bar", desc: l10n.shortcutCommandBarSub)
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { step = 2 }
            } label: {
                Text(l10n.onboardingNext)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .douhuaGlassButton(prominent: true)
            .controlSize(.large)
        }
    }

    private func featureCard(icon: String, color: Color, title: String, desc: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(height: 52)
                .overlay {
                    Image(systemName: icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(color)
                }

            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)

            Text(desc)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
        .douhuaGlass(cornerRadius: 14)
    }

    private func layoutModeStep(l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.onboardingLayoutTitle)
                    .font(.system(size: 24, weight: .bold))
                Text(l10n.onboardingLayoutSub)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 10)

            HStack(spacing: 16) {
                layoutOptionCard(mode: .onDemand, recommended: true, icon: "cursorarrow.click.2", l10n: l10n)
                layoutOptionCard(mode: .live, recommended: false, icon: "arrow.triangle.2.circlepath", l10n: l10n)
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { step = 3 }
            } label: {
                Text(l10n.onboardingNext)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .douhuaGlassButton(prominent: true)
            .controlSize(.large)
        }
    }

    private func layoutOptionCard(mode: LayoutMode, recommended: Bool, icon: String, l10n: L10n) -> some View {
        let selected = appState.settings.layoutMode == mode
        return VStack(spacing: 14) {
            if recommended {
                Text(l10n.recommendedTag)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.pink, in: Capsule())
            } else {
                Color.clear.frame(height: 20)
            }

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Color.accentColor : Color.primary.opacity(0.12))
                .frame(width: 58, height: 58)
                .overlay {
                    Image(systemName: icon)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(selected ? .white : .primary)
                }

            Text(l10n.layoutModeTitle(mode))
                .font(.system(size: 17, weight: .bold))

            Text(l10n.layoutModeSubtitle(mode))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            Spacer()

            Label(selected ? l10n.selectedTag : l10n.selectTag, systemImage: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(selected ? Color.accentColor : .secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 300)
        .douhuaGlass(cornerRadius: 18, interactive: true)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            appState.settings.layoutMode = mode
            appState.saveSettings()
        }
    }

    private func permissionsStep(l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.onboardingPermsTitle)
                    .font(.system(size: 24, weight: .bold))
                Text(l10n.onboardingPermsSub)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)

            HStack(spacing: 12) {
                permissionCard(
                    icon: "camera.viewfinder",
                    title: l10n.screenRecordingCardTitle,
                    desc: l10n.screenRecordingCardDesc,
                    granted: appState.isScreenRecordingGranted,
                    l10n: l10n,
                    action: {
                        appState.requestScreenRecordingWithHUD()
                    }
                )

                permissionCard(
                    icon: "menubar.rectangle",
                    title: l10n.menuBarPlistAccessTitle,
                    desc: l10n.menuBarPlistAccessDesc,
                    granted: appState.hasMenuBarPlistAccess,
                    buttonLabel: appState.hasMenuBarPlistAccess ? l10n.grantedLabel : l10n.grantPlistBookmarkBtn,
                    l10n: l10n,
                    action: {
                        appState.requestMenuBarPlistAccess(attachedTo: hostWindowProvider() ?? NSApp.keyWindow)
                    }
                )

                permissionCard(
                    icon: "hand.point.up.left.fill",
                    title: l10n.accessibilityCardTitle,
                    desc: l10n.accessibilityCardDesc,
                    granted: appState.isAccessibilityGranted,
                    l10n: l10n,
                    action: {
                        appState.requestAccessibilityWithHUD()
                    }
                )
            }

            HStack {
                Label(l10n.launchAtLoginTitle, systemImage: "power.circle.fill")
                    .font(.system(size: 13.5, weight: .medium))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appState.isLaunchAtLoginEnabled },
                    set: { appState.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            .padding(12)
            .douhuaGlass(cornerRadius: 14)

            if !appState.isAccessibilityGranted {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.orange)
                    Text(l10n.onboardingGateWarning)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.orange)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if !appState.hasMenuBarPlistAccess {
                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.gearshape")
                        .foregroundStyle(.blue)
                    Text(l10n.onboardingPlistReminder)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.blue)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(spacing: 6) {
                Button {
                    onCompleted()
                } label: {
                    Text(appState.isAccessibilityGranted ? l10n.onboardingFinishGated : l10n.onboardingFinish)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(appState.isAccessibilityGranted ? .accentColor : .gray)
                .disabled(!appState.isAccessibilityGranted)
                .controlSize(.large)

                if !appState.isAccessibilityGranted {
                    Button {
                        onCompleted()
                    } label: {
                        Text(l10n.onboardingSkipPreviewLink)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            appState.refreshPermissions(force: true)
            permPollTask?.cancel()
            permPollTask = Task {
                while !Task.isCancelled && appState.isOnboardingWindowOpen {
                    appState.refreshPermissions()
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
        .onDisappear {
            permPollTask?.cancel()
            permPollTask = nil
        }
    }

    private func permissionCard(
        icon: String,
        title: String,
        desc: String,
        granted: Bool,
        buttonLabel: String? = nil,
        l10n: L10n,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(granted ? .green : .accentColor)
                }

            Text(title)
                .font(.system(size: 15, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Text(desc)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(5)

            Spacer()

            Button {
                action()
            } label: {
                Text(buttonLabel ?? (granted ? l10n.grantedLabel : l10n.requestAccessBtn))
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .douhuaGlassButton(prominent: true)
            .tint(granted ? .green : .accentColor)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 228)
        .douhuaGlass(cornerRadius: 16)
    }
}
