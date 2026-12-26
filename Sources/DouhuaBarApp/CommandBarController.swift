import AppKit
import SwiftUI
import Observation
import DouhuaBarCore

final class CommandKeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

enum CommandFilterScope: String, CaseIterable, Identifiable {
    case all
    case subMenus
    case icons
    case presets

    var id: String { rawValue }
}

enum CommandSearchEntry: Identifiable, Equatable {
    case menuItem(MenuBarItemSnapshot)
    case subMenuAction(SubMenuActionNode)
    case itemGroup(BarItemGroup)
    case quickAction(id: String, title: String, subtitle: String, iconName: String)
    case preset(BarProfile)

    var id: String {
        switch self {
        case .menuItem(let item): return "item::\(item.id)"
        case .subMenuAction(let node): return "sub::\(node.id)"
        case .itemGroup(let group): return "group::\(group.id.uuidString)"
        case .quickAction(let id, _, _, _): return "action::\(id)"
        case .preset(let p): return "preset::\(p.id.uuidString)"
        }
    }
}

@MainActor
@Observable
final class CommandBarViewModel {
    private struct ItemDigest: Equatable {
        let id: String
        let section: MenuBarSection
        let displayName: String
        let isOffscreen: Bool
    }

    private struct ProfileDigest: Equatable {
        let id: UUID
        let name: String
        let iconName: String
    }

    private struct EntriesCacheKey: Equatable {
        let query: String
        let scope: CommandFilterScope
        let language: AppLanguage
        let displayMode: SeparatorDisplayMode
        let isFocusModeActive: Bool
        let itemDigests: [ItemDigest]
        let subMenuCount: Int
        let groups: [BarItemGroup]
        let profiles: [ProfileDigest]
        let activeProfileID: UUID
    }

    var query: String = ""
    var selectedIndex: Int = 0
    var scope: CommandFilterScope = .all

    @ObservationIgnored private var lastCacheKey: EntriesCacheKey?
    @ObservationIgnored private var cachedEntries: [CommandSearchEntry] = []

    func entries(appState: AppState) -> [CommandSearchEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = EntriesCacheKey(
            query: trimmed,
            scope: scope,
            language: appState.settings.language,
            displayMode: appState.displayMode,
            isFocusModeActive: appState.isFocusModeActive,
            itemDigests: appState.items.map {
                ItemDigest(id: $0.id, section: $0.section, displayName: $0.displayName, isOffscreen: $0.isOffscreen)
            },
            subMenuCount: appState.subMenuNodes.count,
            groups: appState.settings.activeProfile.groups,
            profiles: appState.settings.profiles.map {
                ProfileDigest(id: $0.id, name: $0.name, iconName: $0.iconName)
            },
            activeProfileID: appState.settings.activeProfileId
        )
        if lastCacheKey == cacheKey {
            return cachedEntries
        }
        let lowerQuery = trimmed.lowercased()
        let l10n = appState.l10n
        var combined: [CommandSearchEntry] = []

        if scope == .all || scope == .icons {
            let rankedItems = LayoutClassifier.rankItems(appState.items, query: trimmed)
            combined.append(contentsOf: rankedItems.map { .menuItem($0) })
            let matchingGroups = appState.settings.activeProfile.groups.filter {
                trimmed.isEmpty || LayoutClassifier.fuzzyTextScore(query: lowerQuery, primary: $0.name, corpus: $0.name) > 0
            }
            combined.append(contentsOf: matchingGroups.map { .itemGroup($0) })
        }

        if scope == .all || scope == .subMenus {
            if !trimmed.isEmpty || scope == .subMenus {
                let rankedNodes = LayoutClassifier.rankSubMenuActions(appState.subMenuNodes, query: trimmed)
                combined.append(contentsOf: rankedNodes.prefix(20).map { .subMenuAction($0) })

                let builtInActions: [(id: String, title: String, subtitle: String, iconName: String)] = [
                    (
                        id: "toggleHidden",
                        title: appState.displayMode == .collapsed ? l10n.menuRevealHidden : l10n.menuCollapseHidden,
                        subtitle: l10n.appName,
                        iconName: "eye.slash"
                    ),
                    (
                        id: "toggleFocus",
                        title: l10n.focusModeBadge,
                        subtitle: l10n.appName,
                        iconName: appState.isFocusModeActive ? "moon.fill" : "moon"
                    ),
                    (
                        id: "organizeAll",
                        title: l10n.smartOrganizeBtn,
                        subtitle: l10n.tabMenuBar,
                        iconName: "wand.and.stars"
                    ),
                    (
                        id: "recapture",
                        title: l10n.recapturePreviewsBtn,
                        subtitle: l10n.tabMenuBar,
                        iconName: "arrow.clockwise"
                    ),
                    (
                        id: "openSettings",
                        title: l10n.menuOpenSettings,
                        subtitle: l10n.appName,
                        iconName: "gearshape"
                    )
                ]
                for action in builtInActions {
                    if trimmed.isEmpty
                        || LayoutClassifier.fuzzyTextScore(query: lowerQuery, primary: action.title, corpus: "\(action.title) \(action.subtitle)") > 0 {
                        combined.append(.quickAction(id: action.id, title: action.title, subtitle: action.subtitle, iconName: action.iconName))
                    }
                }
            }
        }

        if scope == .presets || (scope == .all && !trimmed.isEmpty) {
            let matchingProfiles = appState.settings.profiles.filter {
                trimmed.isEmpty || LayoutClassifier.fuzzyTextScore(query: lowerQuery, primary: $0.name, corpus: $0.name) > 0
            }
            combined.append(contentsOf: matchingProfiles.map { .preset($0) })
        }
        lastCacheKey = cacheKey
        cachedEntries = combined
        return combined
    }
}

@MainActor
final class CommandBarController {
    private var panel: CommandKeyPanel?
    private var hostingView: NSHostingView<CommandBarContentView>?
    private weak var appState: AppState?
    private let viewModel = CommandBarViewModel()
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var appliedTheme: FloatingBarTheme?
    private var appliedTintHex: String?

    init(appState: AppState) {
        self.appState = appState
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        guard let appState else { return }
        viewModel.query = ""
        viewModel.selectedIndex = 0
        Task {
            await appState.refreshCatalog(captureSnapshots: true)
            await appState.refreshSubMenuIndex(force: false)
        }

        if panel == nil {
            createPanel(appState: appState)
        } else if appliedTheme != appState.settings.floatingBarTheme || appliedTintHex != appState.settings.floatingBarTintHex {
            rebuildContent(appState: appState)
        }

        guard let panel else { return }
        centerPanel(panel)
        appState.isCommandBarVisible = true
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitors()
    }

    func hide() {
        removeMonitors()
        AppKitTooltipCleaner.dismissStrandedToolTipWindows(clearingRootView: panel?.contentView)
        appState?.isCommandBarVisible = false
        panel?.orderOut(nil)
    }

    private func createPanel(appState: AppState) {
        let p = CommandKeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 650, height: 450),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isFloatingPanel = true
        p.hasShadow = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.tabbingMode = .disallowed
        p.isRestorable = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.panel = p
        rebuildContent(appState: appState)
    }

    private func rebuildContent(appState: AppState) {
        guard let panel else { return }
        let hosting: NSHostingView<CommandBarContentView>
        if let existing = hostingView {
            existing.removeFromSuperview()
            hosting = existing
        } else {
            let view = CommandBarContentView(
                appState: appState,
                viewModel: viewModel,
                onDismiss: { [weak self] in
                    self?.hide()
                }
            )
            let created = NSHostingView(rootView: view)
            created.sizingOptions = []
            self.hostingView = created
            hosting = created
        }

        let container = LiquidGlassContainerFactory.makeBackgroundView(
            theme: appState.settings.floatingBarTheme,
            tintHex: appState.settings.floatingBarTintHex,
            cornerRadius: 22,
            contentView: hosting
        )
        panel.contentView = container
        appliedTheme = appState.settings.floatingBarTheme
        appliedTintHex = appState.settings.floatingBarTintHex
    }

    private func centerPanel(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let frame = screen.visibleFrame
        let x = frame.midX - panel.frame.width * 0.5
        let y = frame.midY + frame.height * 0.14 - panel.frame.height * 0.5
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func installMonitors() {
        removeMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                if !NSMouseInRect(NSEvent.mouseLocation, panel.frame, false) {
                    self.hide()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, event.window == panel, let appState = self.appState else {
                return event
            }
            if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            let entries = self.viewModel.entries(appState: appState)
            switch event.keyCode {
            case 53:
                self.hide()
                return nil
            case 126:
                if !entries.isEmpty {
                    self.viewModel.selectedIndex = max(0, self.viewModel.selectedIndex - 1)
                }
                return nil
            case 125:
                if !entries.isEmpty {
                    self.viewModel.selectedIndex = min(entries.count - 1, self.viewModel.selectedIndex + 1)
                }
                return nil
            case 36:
                if !entries.isEmpty {
                    let safeIdx = max(0, min(self.viewModel.selectedIndex, entries.count - 1))
                    self.trigger(entry: entries[safeIdx], appState: appState)
                }
                return nil
            default:
                if event.modifierFlags.contains(.command) {
                    if event.keyCode == 12 { // ⌘Q -> Quit selected third-party app with confirmation, or dismiss palette
                        if !entries.isEmpty {
                            let safeIdx = max(0, min(self.viewModel.selectedIndex, entries.count - 1))
                            if case .menuItem(let item) = entries[safeIdx], !item.isSystemItem {
                                self.hide()
                                appState.confirmAndQuitMenuBarApp(
                                    pid: item.pid,
                                    bundleIdentifier: item.bundleIdentifier,
                                    appName: item.ownerName
                                )
                                return nil
                            }
                        }
                        self.hide()
                        return nil
                    }
                    if !entries.isEmpty {
                        let safeIdx = max(0, min(self.viewModel.selectedIndex, entries.count - 1))
                        let selected = entries[safeIdx]
                        switch event.keyCode {
                        case 35: // ⌘P -> Pin to Always Shown
                            if case .menuItem(let item) = selected {
                                appState.moveItem(item, to: .alwaysShown)
                                return nil
                            }
                        case 4: // ⌘H -> Archive to Always Hidden
                            if case .menuItem(let item) = selected {
                                appState.moveItem(item, to: .alwaysHidden)
                                return nil
                            }
                        default:
                            break
                        }
                    }
                }
                if event.modifierFlags.contains(.command),
                   let chars = event.charactersIgnoringModifiers,
                   let digit = Int(chars),
                   digit >= 1,
                   digit <= appState.settings.profiles.count {
                    appState.switchProfile(to: appState.settings.profiles[digit - 1].id)
                    return nil
                }
                return event
            }
        }
    }

    func trigger(entry: CommandSearchEntry, appState: AppState) {
        hide()
        Self.execute(entry: entry, appState: appState)
    }

    static func execute(entry: CommandSearchEntry, appState: AppState) {
        switch entry {
        case .menuItem(let item):
            appState.activateItem(item)
        case .subMenuAction(let node):
            appState.executeSubMenuNode(node)
        case .itemGroup(let group):
            appState.activePinnedSubBarGroupID = nil
            appState.pendingFloatingBarAnchorRect = nil
            appState.pendingFloatingBarOpenedFromSubBar = false
            appState.pendingFloatingBarGroupFilterID = group.id
            appState.isFloatingBarOpenedByShowForUpdates = false
            appState.isFloatingBarVisible = true
            appState.onRequestShowFloatingBar?()
            appState.scheduleAutoCollapseIfNeeded()
        case .quickAction(let id, _, _, _):
            switch id {
            case "toggleHidden":
                appState.setDisplayMode(appState.displayMode == .collapsed ? .hiddenExpandedInline : .collapsed)
            case "toggleFocus":
                appState.toggleFocusMode()
            case "organizeAll":
                appState.confirmAndApplySmartOrganization()
            case "recapture":
                Task { await appState.recaptureAllMenuBarGlyphs() }
            case "openSettings":
                appState.onRequestOpenSettings?()
            default:
                break
            }
        case .preset(let profile):
            appState.switchProfile(to: profile.id)
        }
    }

    private func removeMonitors() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}

private struct CommandBarContentView: View {
    var appState: AppState
    @Bindable var viewModel: CommandBarViewModel
    var onDismiss: () -> Void

    @FocusState private var isSearchFocused: Bool

    private var entries: [CommandSearchEntry] {
        viewModel.entries(appState: appState)
    }

    var body: some View {
        let l10n = appState.l10n
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)

                TextField(l10n.commandBarPlaceholder, text: $viewModel.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15.5))
                    .focused($isSearchFocused)
                    .onSubmit {
                        triggerSelected()
                    }

                if !viewModel.query.isEmpty {
                    Button {
                        viewModel.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }

                Text(l10n.escToClose)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Scope filter chips
            DouhuaGlassContainer(spacing: 6) {
                HStack(spacing: 6) {
                    scopeChip(.all, label: l10n.cmdFilterAll)
                    scopeChip(.subMenus, label: "\(l10n.cmdFilterSubMenus) (\(appState.subMenuNodes.count))")
                    scopeChip(.icons, label: l10n.cmdFilterIcons)
                    scopeChip(.presets, label: l10n.cmdFilterPresets)
                    Spacer()
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            Divider().opacity(0.35)

            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "menubar.rectangle")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text(appState.items.isEmpty ? l10n.scanningPlaceholder : l10n.noMatchText(viewModel.query))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let _ = appState.snapshotRevision
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                Group {
                                    switch entry {
                                    case .menuItem(let item):
                                        CommandBarRow(
                                            item: item,
                                            icon: appState.icon(for: item),
                                            sectionTitle: l10n.sectionTitle(item.section),
                                            triggerBadge: l10n.enterToTrigger,
                                            isSelected: index == viewModel.selectedIndex
                                        )
                                    case .subMenuAction(let node):
                                        CommandSubMenuRow(
                                            node: node,
                                            badgeText: l10n.cmdSubMenuBadge,
                                            isSelected: index == viewModel.selectedIndex
                                        )
                                    case .itemGroup(let group):
                                        CommandGenericRow(
                                            iconName: group.iconName,
                                            tint: .blue,
                                            title: group.name,
                                            subtitle: "\(group.canonicalIDs.count) · \(l10n.groupsSectionTitle)",
                                            badgeText: l10n.enterToTrigger,
                                            isSelected: index == viewModel.selectedIndex
                                        )
                                    case .quickAction(_, let title, let subtitle, let iconName):
                                        CommandGenericRow(
                                            iconName: iconName,
                                            tint: .orange,
                                            title: title,
                                            subtitle: subtitle,
                                            badgeText: l10n.cmdSubMenuBadge,
                                            isSelected: index == viewModel.selectedIndex
                                        )
                                    case .preset(let profile):
                                        CommandGenericRow(
                                            iconName: profile.iconName,
                                            tint: .purple,
                                            title: profile.name,
                                            subtitle: l10n.menuSwitchProfile,
                                            badgeText: l10n.cmdPresetBadge,
                                            isSelected: index == viewModel.selectedIndex
                                        )
                                    }
                                }
                                .id(entry.id)
                                .onTapGesture {
                                    viewModel.selectedIndex = index
                                    triggerEntry(entry)
                                }
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: viewModel.selectedIndex) { _, newIdx in
                        if newIdx >= 0 && newIdx < entries.count {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(entries[newIdx].id, anchor: .center)
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.35)

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text(l10n.quickProfilesLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    ForEach(Array(appState.settings.profiles.prefix(4).enumerated()), id: \.element.id) { idx, profile in
                        Button {
                            appState.switchProfile(to: profile.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: profile.iconName)
                                Text(profile.name)
                                Text("⌘\(idx + 1)")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                profile.id == appState.settings.activeProfileId
                                ? Color.accentColor.opacity(0.22)
                                : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Button {
                        onDismiss()
                        appState.toggleFocusMode()
                    } label: {
                        Label(l10n.focusModeBadge, systemImage: "moon.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderless)

                    Button {
                        onDismiss()
                        appState.onRequestOpenSettings?()
                    } label: {
                        Label(l10n.tabMenuBar, systemImage: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                }

                HStack {
                    Text(l10n.cmdFooterHints)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 650, height: 450)
        .onAppear {
            viewModel.selectedIndex = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isSearchFocused = true
            }
        }
        .onChange(of: viewModel.query) { _, _ in
            viewModel.selectedIndex = 0
        }
        .onChange(of: viewModel.scope) { _, _ in
            viewModel.selectedIndex = 0
        }
    }

    private func scopeChip(_ scope: CommandFilterScope, label: String) -> some View {
        let active = viewModel.scope == scope
        return Button {
            viewModel.scope = scope
        } label: {
            Text(label)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .douhuaGlassCapsule(
            clear: !active,
            interactive: true,
            tint: active ? Color.accentColor.opacity(0.22) : nil
        )
    }

    private func triggerSelected() {
        guard !entries.isEmpty else { return }
        let safeIdx = max(0, min(viewModel.selectedIndex, entries.count - 1))
        triggerEntry(entries[safeIdx])
    }

    private func triggerEntry(_ entry: CommandSearchEntry) {
        onDismiss()
        CommandBarController.execute(entry: entry, appState: appState)
    }
}

private struct CommandBarRow: View {
    let item: MenuBarItemSnapshot
    let icon: NSImage
    let sectionTitle: String
    let triggerBadge: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: icon)
                .resizable()
                .renderingMode(icon.isTemplate ? .template : .original)
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.primary)
                .frame(width: 24, height: 22)
                .padding(5)
                .douhuaGlass(cornerRadius: 9, clear: true)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                Text(item.semanticValue.isEmpty ? item.ownerName : "\(item.ownerName) · \(item.semanticValue)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Label(sectionTitle, systemImage: item.section.systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())

            if isSelected {
                Text(triggerBadge)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

private struct CommandSubMenuRow: View {
    let node: SubMenuActionNode
    let badgeText: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.orange)
                .frame(width: 34, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(node.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                Text(node.displayPath)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if isSelected {
                Text(badgeText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.orange, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.orange.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

private struct CommandGenericRow: View {
    let iconName: String
    let tint: Color
    let title: String
    let subtitle: String
    let badgeText: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 18))
                .foregroundStyle(tint)
                .frame(width: 34, height: 32)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if isSelected {
                Text(badgeText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(tint, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? tint.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}
