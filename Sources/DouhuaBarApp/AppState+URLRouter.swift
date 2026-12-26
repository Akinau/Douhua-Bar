import AppKit
import DouhuaBarCore
import Foundation

extension AppState {
    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "douhuabar" else { return }
        let host = url.host?.lowercased() ?? ""
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryDict = Dictionary(
            (components?.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let v = item.value else { return nil }
                return (item.name, v)
            },
            uniquingKeysWith: { _, new in new }
        )

        switch host {
        case "toggle":
            toggleFloatingBar()
        case "collapse":
            setDisplayMode(.collapsed)
        case "expand":
            setDisplayMode(.hiddenExpandedInline)
        case "activate":
            let targetID = queryDict["id"] ?? ""
            let targetBundle = queryDict["bundle"] ?? ""
            let clickKind: MenuBarClickKind = (queryDict["click"]?.lowercased() == "right") ? .right : .left
            let match: MenuBarItemSnapshot? = {
                if !targetID.isEmpty,
                   let exact = items.first(where: { $0.key.canonicalID == targetID }) {
                    return exact
                }
                if !targetBundle.isEmpty {
                    return items.first(where: { $0.bundleIdentifier.caseInsensitiveCompare(targetBundle) == .orderedSame })
                        ?? items.first(where: { BundleIdentityMatcher.isDirectCompanionHelper($0.bundleIdentifier, targetBundle) })
                }
                return nil
            }()
            if let match, confirmURLAction(l10n.urlActionActivate(match.displayName)) {
                activateItem(match, clickKind: clickKind)
            }
        case "command":
            onRequestToggleCommandBar?()
        case "settings":
            onRequestOpenSettings?()
        case "organize":
            if confirmURLAction(l10n.urlActionToggleOrganize) {
                toggleOrganizeMode()
            }
        case "focus":
            guard confirmURLAction(l10n.urlActionFocus) else { return }
            switch queryDict["state"]?.lowercased() {
            case "on":
                if !isFocusModeActive { toggleFocusMode() }
            case "off":
                if isFocusModeActive { toggleFocusMode() }
            default:
                toggleFocusMode()
            }
        case "closewindows":
            isFloatingBarOpenedByShowForUpdates = false
            onRequestHideFloatingBar?()
            isFloatingBarVisible = false
            onRequestCloseManagementWindows?()
        case "reset":
            if confirmURLAction(l10n.urlActionReset) {
                resetMenuBarVisibility()
            }
        case "dumpcatalog":
            guard confirmURLAction(l10n.urlActionDumpCatalog) else { return }
            struct DumpRow: Codable {
                let canonicalID: String
                let displayName: String
                let bundleIdentifier: String
                let pid: Int32
                let section: String
                let isOffscreen: Bool
                let hasLiveSnapshot: Bool
            }
            let rows = items.map { item in
                DumpRow(
                    canonicalID: item.key.canonicalID,
                    displayName: item.displayName,
                    bundleIdentifier: item.bundleIdentifier,
                    pid: item.pid,
                    section: item.section.rawValue,
                    isOffscreen: item.isOffscreen,
                    hasLiveSnapshot: liveSnapshotIfAvailable(for: item) != nil
                )
            }
            let outURL = store.fileURL.deletingLastPathComponent()
                .appendingPathComponent("runtimeCatalogSnapshot.json", isDirectory: false)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(rows) {
                try? data.write(to: outURL, options: .atomic)
            }
        case "diagnostics":
            switch queryDict["action"]?.lowercased() ?? "export" {
            case "start", "on", "enable":
                if confirmURLAction(l10n.urlActionDiagnosticsStart) {
                    setDiagnosticCaptureEnabled(true)
                }
            case "stop", "off", "disable":
                if confirmURLAction(l10n.urlActionDiagnosticsStop) {
                    setDiagnosticCaptureEnabled(false)
                }
            case "clear":
                if confirmURLAction(l10n.urlActionClearLogs) {
                    clearDiagnosticLogs()
                }
            case "open":
                openDiagnosticLogsDirectory()
            default:
                guard confirmURLAction(l10n.urlActionDiagnosticsExport) else { return }
                let targetURL = DiagnosticService.defaultExportZipURL(
                    logsDirectoryURL: DiagnosticRecorder.shared.logsDirectoryURL
                )
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.exportDiagnosticBundle(to: targetURL)
                }
            }
        case "quit":
            if confirmURLAction(l10n.urlActionQuit) {
                requestExplicitQuit()
            }
        case "preset":
            let trimmed = (queryDict["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let match = settings.profiles.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame })
                ?? settings.profiles.first(where: { $0.name.localizedCaseInsensitiveContains(trimmed) })
            if let match,
               confirmURLAction("\(l10n.urlActionSwitchProfile): \(match.name)") {
                switchProfile(to: match.id)
            }
        case "notify":
            guard settings.enabledToppings.contains(.aiAgentHub),
                  confirmURLAction(l10n.urlActionNotify) else { return }
            if let dismissID = queryDict["dismiss"] {
                toppingsService.dismissAgentStatus(id: dismissID)
            } else {
                let entry = AgentStatusEntry(
                    id: queryDict["id"] ?? UUID().uuidString,
                    source: queryDict["source"] ?? "Agent",
                    state: queryDict["state"] ?? "running",
                    title: queryDict["title"] ?? "Task running",
                    focusBundle: ""
                )
                toppingsService.upsertAgentStatus(entry, notifyUser: true, allowExternalFocusBundle: false)
            }
            onRequestSyncToppingsIsland?()
        default:
            onRequestOpenSettings?()
        }
    }

    func confirmURLAction(_ name: String) -> Bool {
        guard !isConfirmingURLAction else { return false }
        isConfirmingURLAction = true
        defer { isConfirmingURLAction = false }

        let alert = NSAlert()
        alert.messageText = l10n.urlConfirmTitle(name)
        alert.addButton(withTitle: l10n.cancelBtn)
        alert.addButton(withTitle: l10n.allowBtn)
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}
