import AppKit
import SwiftUI
import DouhuaBarCore

final class PermissionHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Floating Liquid Glass HUD providing a draggable app icon and one-click recovery when macOS TCC omits the app.
@MainActor
final class PermissionHelperHUDController {
    private var panel: PermissionHUDPanel?
    private weak var appState: AppState?
    private var currentTarget: PermissionTargetKind = .accessibility
    private var pollTask: Task<Void, Never>?

    init(appState: AppState) {
        self.appState = appState
    }

    func show(target: PermissionTargetKind) {
        guard let appState else { return }
        currentTarget = target

        if panel == nil {
            let p = PermissionHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 112),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isFloatingPanel = true
            p.hasShadow = true
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.tabbingMode = .disallowed
            p.isRestorable = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = p
        }

        rebuildContent(appState: appState)
        if let panel {
            positionAtBottomCenter(panel)
            panel.orderFrontRegardless()
        }
        startPolling()
    }

    func hide() {
        pollTask?.cancel()
        pollTask = nil
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
        panel?.orderOut(nil)
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
    }

    private func rebuildContent(appState: AppState) {
        guard let panel else { return }
        let view = PermissionHUDContentView(
            appState: appState,
            selectedTarget: currentTarget,
            onSelectTarget: { [weak self] kind in
                self?.currentTarget = kind
                self?.rebuildContent(appState: appState)
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []

        let container = LiquidGlassContainerFactory.makeBackgroundView(
            theme: .liquidGlassRegular,
            tintHex: appState.settings.floatingBarTintHex,
            cornerRadius: 24,
            contentView: hosting
        )
        panel.contentView = container
    }

    private func positionAtBottomCenter(_ panel: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let x = vf.midX - panel.frame.width * 0.5
        let y = vf.minY + 34
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.panel?.isVisible == true else { break }
                self.appState?.refreshPermissions(force: true)
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }
}

private struct PermissionHUDContentView: View {
    var appState: AppState
    var selectedTarget: PermissionTargetKind
    var onSelectTarget: (PermissionTargetKind) -> Void
    var onClose: () -> Void

    private var isGranted: Bool {
        switch selectedTarget {
        case .accessibility: return appState.isAccessibilityGranted
        case .screenRecording: return appState.isScreenRecordingGranted
        }
    }

    var body: some View {
        let l10n = appState.l10n
        HStack(spacing: 14) {
            // Dashed drop-source box containing real draggable .app bundle icon
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isGranted ? Color.green.opacity(0.7) : Color.accentColor.opacity(0.8),
                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                    .frame(width: 68, height: 68)

                DraggableAppIconRepresentable()
                    .frame(width: 52, height: 52)
                    .help(l10n.hudDragInstruction)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { selectedTarget },
                        set: { onSelectTarget($0) }
                    )) {
                        Text(l10n.hudAccessibilityTitle).tag(PermissionTargetKind.accessibility)
                        Text(l10n.hudScreenRecordingTitle).tag(PermissionTargetKind.screenRecording)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)

                    HStack(spacing: 4) {
                        Image(systemName: isGranted ? "checkmark.circle.fill" : "clock.fill")
                            .foregroundStyle(isGranted ? .green : .orange)
                        Text(isGranted ? l10n.grantedLabel : l10n.notGrantedLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isGranted ? .green : .orange)
                    }
                }

                Text(l10n.hudDragInstruction)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Button(l10n.openSystemSettingsBtn) {
                        if selectedTarget == .accessibility {
                            appState.catalogService.openAccessibilitySettings()
                        } else {
                            appState.catalogService.openScreenRecordingSettings()
                        }
                    }
                    .douhuaGlassButton()
                    .controlSize(.small)

                    Button(l10n.hudLocateInFinderBtn) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .douhuaGlassButton()
                    .controlSize(.small)

                    Button(l10n.hudTriggerPromptBtn) {
                        if selectedTarget == .accessibility {
                            _ = appState.catalogService.hasAccessibilityPermission(prompt: true)
                        } else {
                            _ = appState.catalogService.requestScreenRecordingPermission()
                        }
                        appState.refreshPermissions()
                    }
                    .douhuaGlassButton()
                    .controlSize(.small)
                }
            }

            Spacer(minLength: 4)

            Button(l10n.hudSkipDoneBtn) {
                onClose()
            }
            .douhuaGlassButton(prominent: true)
            .tint(isGranted ? .green : .secondary)
            .controlSize(.regular)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 540, height: 112)
    }
}

/// AppKit NSView acting as an authentic NSDraggingSource for Bundle.main.bundleURL so System Settings accepts drops.
private struct DraggableAppIconRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> DraggableBundleIconNSView {
        DraggableBundleIconNSView()
    }

    func updateNSView(_ nsView: DraggableBundleIconNSView, context: Context) {}
}

private final class DraggableBundleIconNSView: NSView, NSDraggingSource {
    private let imageView = NSImageView()
    private var mouseDownEvent: NSEvent?
    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageView.image = NSApp.applicationIconImage ?? NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Douhua Bar")
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4.0 else { return }
        didStartDrag = true
        let startEvent = mouseDownEvent ?? event
        let bundleURL = Bundle.main.bundleURL as NSURL
        let draggingItem = NSDraggingItem(pasteboardWriter: bundleURL)
        let icon = imageView.image ?? NSImage()
        draggingItem.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [draggingItem], event: startEvent, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        mouseDownLocation = nil
        didStartDrag = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return .copy
        case .withinApplication:
            return .copy
        @unknown default:
            return .copy
        }
    }
}
