import Foundation
import CoreGraphics

/// Modular optional extensions ("Douhua Toppings") — strictly 0 overhead when disabled.
public enum ToppingIdentifier: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case fileDropBowl
    case aiAgentHub

    public var id: String { rawValue }
}

/// Active AI Agent status capsule posted via `douhua notify` or `douhuabar://notify`.
public struct AgentStatusEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var source: String
    public var state: String
    public var title: String
    public var focusBundle: String
    public var updatedAt: Date

    public init(
        id: String,
        source: String,
        state: String,
        title: String,
        focusBundle: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.source = source
        self.state = state
        self.title = title
        self.focusBundle = focusBundle
        self.updatedAt = updatedAt
    }

    private static let isoWithFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoBasic = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = (try c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        id = rawID.isEmpty ? UUID().uuidString : rawID
        let rawSource = (try c.decodeIfPresent(String.self, forKey: .source))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        source = rawSource.isEmpty ? "Agent" : rawSource
        let rawTitle = (try c.decode(String.self, forKey: .title)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .title, in: c, debugDescription: "Empty title")
        }
        title = rawTitle
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "info"
        focusBundle = try c.decodeIfPresent(String.self, forKey: .focusBundle) ?? ""
        if let decodedDate = try? c.decodeIfPresent(Date.self, forKey: .updatedAt) {
            updatedAt = decodedDate
        } else if let isoString = try? c.decodeIfPresent(String.self, forKey: .updatedAt) {
            updatedAt = (try? Self.isoWithFractional.parse(isoString))
                ?? (try? Self.isoBasic.parse(isoString))
                ?? Date()
        } else {
            updatedAt = Date()
        }
    }
}

/// OS-version-adaptive runtime strategy for menu bar discovery and idle scanning cadence.
public struct MenuBarPlatformStrategy: Equatable, Sendable {
    public let usesModernSceneHostedMenuBar: Bool
    public let shouldMonitorLayer25WindowList: Bool
    public let emptyAXCacheTTL: TimeInterval
    public let idleFullScanIntervalMs: Int
    public let fallbackIdleScanSkipWindow: TimeInterval

    public init(
        usesModernSceneHostedMenuBar: Bool,
        shouldMonitorLayer25WindowList: Bool,
        emptyAXCacheTTL: TimeInterval,
        idleFullScanIntervalMs: Int,
        fallbackIdleScanSkipWindow: TimeInterval
    ) {
        self.usesModernSceneHostedMenuBar = usesModernSceneHostedMenuBar
        self.shouldMonitorLayer25WindowList = shouldMonitorLayer25WindowList
        self.emptyAXCacheTTL = emptyAXCacheTTL
        self.idleFullScanIntervalMs = idleFullScanIntervalMs
        self.fallbackIdleScanSkipWindow = fallbackIdleScanSkipWindow
    }

    public static func resolve(
        osMajorVersion: Int,
        isMenuBarClientCoreAvailable: Bool
    ) -> MenuBarPlatformStrategy {
        let modern = (osMajorVersion >= 26) || isMenuBarClientCoreAvailable
        if modern {
            return MenuBarPlatformStrategy(
                usesModernSceneHostedMenuBar: true,
                shouldMonitorLayer25WindowList: false,
                emptyAXCacheTTL: 28.0,
                idleFullScanIntervalMs: 30_000,
                fallbackIdleScanSkipWindow: 28.0
            )
        }
        return MenuBarPlatformStrategy(
            usesModernSceneHostedMenuBar: false,
            shouldMonitorLayer25WindowList: true,
            emptyAXCacheTTL: 65.0,
            idleFullScanIntervalMs: 60_000,
            fallbackIdleScanSkipWindow: 58.0
        )
    }
}

/// Active localhost development TCP listener discovered on demand when `aiAgentHub` is enabled.
public struct DevPortInfo: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(pid):\(port)" }
    public var port: Int
    public var pid: Int32
    public var processName: String

    public init(port: Int, pid: Int32, processName: String) {
        self.port = port
        self.pid = pid
        self.processName = processName
    }
}

/// User-defined folder/group of menu bar items inside the Organizer & Douhua Bar.
public struct BarItemGroup: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var iconName: String
    public var canonicalIDs: [String]
    public var pinAsMenuBarFolder: Bool
    public var folderIconSymbol: String

    public init(
        id: UUID = UUID(),
        name: String,
        iconName: String = "folder.fill",
        canonicalIDs: [String] = [],
        pinAsMenuBarFolder: Bool = false,
        folderIconSymbol: String = "folder.fill"
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.canonicalIDs = canonicalIDs
        self.pinAsMenuBarFolder = pinAsMenuBarFolder
        self.folderIconSymbol = folderIconSymbol
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Group"
        let decodedIcon = try c.decodeIfPresent(String.self, forKey: .iconName) ?? "folder.fill"
        self.iconName = decodedIcon
        self.canonicalIDs = try c.decodeIfPresent([String].self, forKey: .canonicalIDs) ?? []
        self.pinAsMenuBarFolder = try c.decodeIfPresent(Bool.self, forKey: .pinAsMenuBarFolder) ?? false
        self.folderIconSymbol = try c.decodeIfPresent(String.self, forKey: .folderIconSymbol) ?? decodedIcon
    }
}

/// Snapshot metadata for 15-version local configuration rollback.
public struct ConfigSnapshotMeta: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { filename }
    public var filename: String
    public var createdAt: Date
    public var url: URL

    public init(filename: String, createdAt: Date, url: URL) {
        self.filename = filename
        self.createdAt = createdAt
        self.url = url
    }
}

/// Coordinate space conversion utilities between Quartz/AX (top-left origin) and AppKit (bottom-left origin).
public enum ScreenCoordinateSpace {
    public static func quartzToAppKit(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }
}

/// Indexed sub-menu command discovered by AXSubMenuIndexer.
public struct SubMenuActionNode: Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var itemCanonicalID: String
    public var ownerName: String
    public var title: String
    public var pathComponents: [String]
    public var depth: Int

    public init(
        id: String,
        itemCanonicalID: String,
        ownerName: String,
        title: String,
        pathComponents: [String],
        depth: Int
    ) {
        self.id = id
        self.itemCanonicalID = itemCanonicalID
        self.ownerName = ownerName
        self.title = title
        self.pathComponents = pathComponents
        self.depth = depth
    }

    public var displayPath: String {
        pathComponents.joined(separator: " ▸ ")
    }
}

/// Real process memory & CPU usage metrics for Process Hygiene tab.
public struct ProcessHygieneMetrics: Identifiable, Equatable, Hashable, Sendable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var appName: String
    public var bundleIdentifier: String
    public var memoryMB: Double
    public var cpuSeconds: Double
    public var clickCount: Int

    public init(
        pid: Int32,
        appName: String,
        bundleIdentifier: String,
        memoryMB: Double,
        cpuSeconds: Double,
        clickCount: Int
    ) {
        self.pid = pid
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.memoryMB = memoryMB
        self.cpuSeconds = cpuSeconds
        self.clickCount = clickCount
    }

    public var isHeavyIdleCandidate: Bool {
        memoryMB >= 200.0 && clickCount == 0
    }
}

/// Supported UI display languages for Douhua Bar.
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case ja
    case en

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .system: return "跟随系统 / Auto"
        case .zhHans: return "简体中文"
        case .ja: return "日本語"
        case .en: return "English"
        }
    }

    public func resolvedLanguageCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        switch self {
        case .zhHans: return "zh-Hans"
        case .ja: return "ja"
        case .en: return "en"
        case .system:
            for lang in preferredLanguages {
                let lower = lang.lowercased()
                if lower.hasPrefix("zh") { return "zh-Hans" }
                if lower.hasPrefix("ja") { return "ja" }
                if lower.hasPrefix("en") { return "en" }
            }
            return "en"
        }
    }
}

/// Organization policy inspired by Bartender 7's Layout Mode step.
public enum LayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case onDemand
    case live

    public var id: String { rawValue }
}

/// macOS 27 hiding backend selector (Bartender 7 Compatibility Control Center vs Assessment Mode vs Classic Spacer).
public enum MacOS27HidingEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Writes per-app `isAllowed` flags in `group.com.apple.controlcenter.plist` (`TrackedApplications`),
    /// hiding only chosen third-party apps while leaving Focus Mode & Clock 100% macOS native.
    case controlCenterNative
    /// Uses `MenuBarClientCore` (`MBAssessmentModeAssertion`) allowlist without extra file prompts;
    /// macOS restricts system items to IDs `0...8`, so Focus Mode is shown via Douhua Mirror.
    case assessmentMode
    /// Uses a classic invisible status item spacer divider (compatible with all macOS versions).
    case classicSpacer

    public var id: String { rawValue }
}

/// Logical visibility zone in the macOS menu bar.
public enum MenuBarSection: String, Codable, CaseIterable, Identifiable, Sendable {
    case alwaysShown
    case hidden
    case alwaysHidden

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .alwaysShown:
            return "eye.fill"
        case .hidden:
            return "eye.slash"
        case .alwaysHidden:
            return "archivebox"
        }
    }
}

/// Primary action triggered when left-clicking Douhua Bar's menu bar icon.
public enum PrimaryClickAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case floatingBar
    case inlineExpand
    case commandBar

    public var id: String { rawValue }
}

/// Menu bar icon spacing preset using macOS global NSStatusItemSpacing/SelectionPadding.
public enum MenuBarSpacingPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case systemDefault
    case spacious
    case compact
    case tight

    public var id: String { rawValue }

    public var spacingPixels: Int? {
        switch self {
        case .systemDefault: return nil
        case .spacious: return 14
        case .compact: return 6
        case .tight: return 2
        }
    }

    public var selectionPaddingPixels: Int? {
        switch self {
        case .systemDefault: return nil
        case .spacious: return 10
        case .compact: return 4
        case .tight: return 2
        }
    }
}

/// System status item disabled inside macOS System Settings -> Menu Bar / Control Center.
public struct DisabledSystemItemInfo: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { moduleKey }
    public var moduleKey: String
    public var sfSymbolName: String
    public var localizedKey: String

    public init(moduleKey: String, sfSymbolName: String, localizedKey: String) {
        self.moduleKey = moduleKey
        self.sfSymbolName = sfSymbolName
        self.localizedKey = localizedKey
    }
}

/// Menu bar background visual styling mode.
public enum MenuBarPillStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case fullBarTint
    case separatePills

    public var id: String { rawValue }
}

public struct MenuBarStylingConfig: Codable, Equatable, Hashable, Sendable {
    public var isEnabled: Bool
    public var style: MenuBarPillStyle
    public var tintHex: String
    public var opacity: Double
    public var cornerRadius: Double
    public var showBorderHighlight: Bool
    public var roundTopScreenCorners: Bool
    public var screenCornerRadius: Double

    public init(
        isEnabled: Bool = false,
        style: MenuBarPillStyle = .separatePills,
        tintHex: String = "#1E293B",
        opacity: Double = 0.28,
        cornerRadius: Double = 10,
        showBorderHighlight: Bool = true,
        roundTopScreenCorners: Bool = false,
        screenCornerRadius: Double = 14.0
    ) {
        self.isEnabled = isEnabled
        self.style = style
        self.tintHex = tintHex
        self.opacity = opacity
        self.cornerRadius = cornerRadius
        self.showBorderHighlight = showBorderHighlight
        self.roundTopScreenCorners = roundTopScreenCorners
        self.screenCornerRadius = screenCornerRadius
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.style = try c.decodeIfPresent(MenuBarPillStyle.self, forKey: .style) ?? .separatePills
        self.tintHex = try c.decodeIfPresent(String.self, forKey: .tintHex) ?? "#1E293B"
        self.opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.28
        self.cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 10
        self.showBorderHighlight = try c.decodeIfPresent(Bool.self, forKey: .showBorderHighlight) ?? true
        self.roundTopScreenCorners = try c.decodeIfPresent(Bool.self, forKey: .roundTopScreenCorners) ?? false
        self.screenCornerRadius = try c.decodeIfPresent(Double.self, forKey: .screenCornerRadius) ?? 14.0
    }
}

public struct ShowForUpdatesConfig: Codable, Equatable, Hashable, Sendable {
    public var isEnabled: Bool
    public var revealSeconds: Double
    public var watchedCanonicalIDs: Set<String>
    public var enableVisualBadgeDiff: Bool
    public var visualDifferenceThresholdPercent: Double

    public init(
        isEnabled: Bool = false,
        revealSeconds: Double = 6.0,
        watchedCanonicalIDs: Set<String> = [],
        enableVisualBadgeDiff: Bool = true,
        visualDifferenceThresholdPercent: Double = 2.0
    ) {
        self.isEnabled = isEnabled
        self.revealSeconds = revealSeconds
        self.watchedCanonicalIDs = watchedCanonicalIDs
        self.enableVisualBadgeDiff = enableVisualBadgeDiff
        self.visualDifferenceThresholdPercent = visualDifferenceThresholdPercent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.revealSeconds = try c.decodeIfPresent(Double.self, forKey: .revealSeconds) ?? 6.0
        self.watchedCanonicalIDs = try c.decodeIfPresent(Set<String>.self, forKey: .watchedCanonicalIDs) ?? []
        self.enableVisualBadgeDiff = try c.decodeIfPresent(Bool.self, forKey: .enableVisualBadgeDiff) ?? true
        self.visualDifferenceThresholdPercent = try c.decodeIfPresent(Double.self, forKey: .visualDifferenceThresholdPercent) ?? 2.0
    }

    private static let highFrequencyTelemetryBundlesLower: Set<String> = [
        "com.bjango.istatmenus.status",
        "com.metacubex.clashx.meta",
        "com.crystalidea.macsfancontrol",
        "com.tencent.lemonmonitor",
        "eu.exelban.stats",
        "com.apple.controlcenter"
    ]

    public func watches(canonicalID: String) -> Bool {
        guard isEnabled else { return false }
        if !watchedCanonicalIDs.isEmpty {
            return watchedCanonicalIDs.contains(canonicalID)
        }
        // When watching all by default, skip continuous live-speed/sensor gauges so they never cause show/hide loops.
        let bundle = canonicalID.components(separatedBy: "::").first ?? canonicalID
        if Self.highFrequencyTelemetryBundlesLower.contains(bundle.lowercased()) {
            return false
        }
        return true
    }
}

public struct CodableRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
}

public struct MenuBarItemKey: Codable, Equatable, Hashable, Sendable {
    public var bundleIdentifier: String
    public var itemTitle: String
    public var axIdentifier: String

    public init(bundleIdentifier: String, itemTitle: String, axIdentifier: String = "") {
        self.bundleIdentifier = bundleIdentifier
        self.itemTitle = itemTitle
        self.axIdentifier = axIdentifier
    }

    public var canonicalID: String {
        let primaryToken = axIdentifier.isEmpty ? itemTitle : axIdentifier
        let normalized = primaryToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty {
            return bundleIdentifier
        }
        return "\(bundleIdentifier)::\(normalized)"
    }
}

public struct MenuBarItemSnapshot: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(pid)::\(windowID)::\(key.canonicalID)" }
    public var key: MenuBarItemKey
    public var displayName: String
    public var ownerName: String
    public var bundleIdentifier: String
    public var pid: Int32
    public var windowID: UInt32
    public var bounds: CodableRect
    public var section: MenuBarSection
    public var axTitle: String
    public var axDescription: String
    /// Semantic text value extracted via AX (e.g. "1.2 MB/s", "86%", "Connected") for Mode A zero-capture rendering.
    public var semanticValue: String
    public var isMovable: Bool
    public var isSystemItem: Bool
    public var isOffscreen: Bool

    public init(
        key: MenuBarItemKey,
        displayName: String,
        ownerName: String,
        bundleIdentifier: String,
        pid: Int32,
        windowID: UInt32,
        bounds: CodableRect,
        section: MenuBarSection,
        axTitle: String = "",
        axDescription: String = "",
        semanticValue: String = "",
        isMovable: Bool = true,
        isSystemItem: Bool = false,
        isOffscreen: Bool = false
    ) {
        self.key = key
        self.displayName = displayName
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.windowID = windowID
        self.bounds = bounds
        self.section = section
        self.axTitle = axTitle
        self.axDescription = axDescription
        self.semanticValue = semanticValue
        self.isMovable = isMovable
        self.isSystemItem = isSystemItem
        self.isOffscreen = isOffscreen
    }

    public var searchableText: String {
        [displayName, ownerName, bundleIdentifier, axTitle, axDescription, semanticValue]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Lightweight persisted status-item topology template for a third-party app bundle
/// so single-process multi-icon apps (2+ status items in 1 PID) and multi-instance apps
/// materialize all of their icons immediately on cold launch while collapsed.
public struct PersistedStatusItemTemplate: Codable, Equatable, Hashable, Sendable {
    public var key: MenuBarItemKey
    public var displayName: String
    public var ownerName: String
    public var bundleIdentifier: String
    public var isMovable: Bool

    public init(
        key: MenuBarItemKey,
        displayName: String,
        ownerName: String,
        bundleIdentifier: String,
        isMovable: Bool = true
    ) {
        self.key = key
        self.displayName = displayName
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.isMovable = isMovable
    }
}

public enum SpacerStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case blank
    case verticalLine
    case dot
    case pill
    case customText

    public var id: String { rawValue }
}

public struct SpacerItemConfig: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var isEnabled: Bool
    public var style: SpacerStyle
    public var width: Double
    public var customText: String

    public init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        style: SpacerStyle = .verticalLine,
        width: Double = 18,
        customText: String = "✦"
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.style = style
        self.width = width
        self.customText = customText
    }
}

public enum MainIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case ellipsis
    case douhuaBowl
    case sliders
    case chevron
    case waveform
    case bento
    case custom

    public var id: String { rawValue }

    public func sfSymbolName(isExpanded: Bool) -> String {
        switch self {
        case .ellipsis:
            return isExpanded ? "ellipsis.circle.fill" : "ellipsis.circle"
        case .douhuaBowl:
            return "cup.and.saucer.fill"
        case .sliders:
            return "slider.horizontal.3"
        case .chevron:
            return isExpanded ? "chevron.right.circle.fill" : "chevron.left.circle"
        case .waveform:
            return "chart.bar.fill"
        case .bento:
            return isExpanded ? "square.grid.2x2.fill" : "square.grid.2x2"
        case .custom:
            return "sparkles"
        }
    }
}

public enum FloatingBarTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case liquidGlassRegular
    case liquidGlassClear
    case frostedDark
    case frostedLight
    case tintedAccent

    public var id: String { rawValue }
}

public struct ShortcutKeyCombo: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public static let disabled = ShortcutKeyCombo(keyCode: 0, carbonModifiers: 0)
    public static let defaultCommandBar = ShortcutKeyCombo(keyCode: 49, carbonModifiers: 2048)
    public static let defaultToggleHidden = ShortcutKeyCombo(keyCode: 4, carbonModifiers: 256 | 512)
    public static let defaultToggleFloatingBar = ShortcutKeyCombo(keyCode: 37, carbonModifiers: 256 | 512)
    public static let defaultToggleOrganize = ShortcutKeyCombo(keyCode: 31, carbonModifiers: 4096 | 2048)
    public static let defaultToggleFocusMode = ShortcutKeyCombo(keyCode: 3, carbonModifiers: 4096 | 2048)

    public var isDisabled: Bool {
        keyCode == 0 && carbonModifiers == 0
    }

    public var displayString: String {
        guard !isDisabled else { return "—" }
        var parts: [String] = []
        if (carbonModifiers & 4096) != 0 { parts.append("⌃") }
        if (carbonModifiers & 2048) != 0 { parts.append("⌥") }
        if (carbonModifiers & 512) != 0 { parts.append("⇧") }
        if (carbonModifiers & 256) != 0 { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 76: return "Enter"
        case 53: return "Esc"
        case 48: return "Tab"
        case 51: return "⌫"
        case 117: return "⌦"
        case 115: return "Home"
        case 119: return "End"
        case 116: return "PageUp"
        case 121: return "PageDown"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 0: return "A"
        case 11: return "B"
        case 8: return "C"
        case 2: return "D"
        case 14: return "E"
        case 3: return "F"
        case 5: return "G"
        case 4: return "H"
        case 34: return "I"
        case 38: return "J"
        case 40: return "K"
        case 37: return "L"
        case 46: return "M"
        case 45: return "N"
        case 31: return "O"
        case 35: return "P"
        case 12: return "Q"
        case 15: return "R"
        case 1: return "S"
        case 17: return "T"
        case 32: return "U"
        case 9: return "V"
        case 13: return "W"
        case 7: return "X"
        case 16: return "Y"
        case 6: return "Z"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        case 29: return "0"
        case 27: return "-"
        case 24: return "="
        case 33: return "["
        case 30: return "]"
        case 42: return "\\"
        case 41: return ";"
        case 39: return "'"
        case 43: return ","
        case 47: return "."
        case 44: return "/"
        case 50: return "`"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        case 105: return "F13"
        case 107: return "F14"
        case 113: return "F15"
        case 106: return "F16"
        case 64: return "F17"
        case 79: return "F18"
        case 80: return "F19"
        case 90: return "F20"
        case 65: return "Num ."
        case 67: return "Num *"
        case 69: return "Num +"
        case 71: return "Clear"
        case 75: return "Num /"
        case 78: return "Num -"
        case 81: return "Num ="
        case 82: return "Num 0"
        case 83: return "Num 1"
        case 84: return "Num 2"
        case 85: return "Num 3"
        case 86: return "Num 4"
        case 87: return "Num 5"
        case 88: return "Num 6"
        case 89: return "Num 7"
        case 91: return "Num 8"
        case 92: return "Num 9"
        default: return "Key(\(keyCode))"
        }
    }
}

/// Customizable modifier + right-click gesture to quick-hide any visible top menu bar icon.
public enum MenuBarQuickHideModifier: String, Codable, CaseIterable, Identifiable, Sendable {
    case optionRightClick
    case controlRightClick
    case commandOptionRightClick
    case shiftOptionRightClick
    case disabled

    public var id: String { rawValue }

    public var isEnabled: Bool {
        self != .disabled
    }

    /// Exact modifier match (ignoring unrelated device-independent flags like caps lock).
    public func matches(command: Bool, option: Bool, control: Bool, shift: Bool) -> Bool {
        switch self {
        case .optionRightClick:
            return option && !command && !control && !shift
        case .controlRightClick:
            return control && !command && !option && !shift
        case .commandOptionRightClick:
            return command && option && !control && !shift
        case .shiftOptionRightClick:
            return shift && option && !command && !control
        case .disabled:
            return false
        }
    }
}

/// Detects duplicate enabled global shortcuts so Settings can flag potential conflicts.
public enum HotkeyConflictDetector {
    public static func conflictingIdentifiers(in bindings: [(id: String, combo: ShortcutKeyCombo)]) -> Set<String> {
        var idsByCombo: [ShortcutKeyCombo: [String]] = [:]
        for binding in bindings where !binding.combo.isDisabled {
            idsByCombo[binding.combo, default: []].append(binding.id)
        }
        var conflicts = Set<String>()
        for (_, ids) in idsByCombo where ids.count >= 2 {
            conflicts.formUnion(ids)
        }
        return conflicts
    }

    public static func conflictingIdentifiers(in settings: DouhuaBarSettings) -> Set<String> {
        var bindings: [(id: String, combo: ShortcutKeyCombo)] = [
            ("commandBar", settings.commandBarHotkey),
            ("toggleHidden", settings.toggleHiddenHotkey),
            ("toggleFloatingBar", settings.toggleFloatingBarHotkey),
            ("toggleOrganize", settings.toggleOrganizeHotkey),
            ("toggleFocusMode", settings.toggleFocusModeHotkey)
        ]
        for key in settings.perItemHotkeys.keys.sorted() {
            if let combo = settings.perItemHotkeys[key] {
                bindings.append(("item:\(key)", combo))
            }
        }
        return conflictingIdentifiers(in: bindings)
    }
}

public enum EmptyMenuBarClickMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case singleClick
    case doubleClick

    public var id: String { rawValue }
}

public enum TriggerRestorationPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case keepApplied
    case restorePrevious

    public var id: String { rawValue }
}

public enum TriggerCondition: Codable, Equatable, Hashable, Sendable {
    case batteryPower
    case acPower
    case darkMode
    case lightMode
    case builtInDisplayOnly
    case externalDisplayConnected
    case microphoneActive
    case screenSharingActive
    case frontmostApp(bundleIdentifier: String, appName: String)
    case wifiSSID(ssid: String)
    case batteryBelow(percent: Int)
    case timeSchedule(startMinutes: Int, endMinutes: Int)
}

public enum TriggerAction: Codable, Equatable, Hashable, Sendable {
    case switchProfile(profileId: UUID)
    case revealHiddenSection
    case collapseHiddenSection
    case openFloatingBar
}

public struct AutomationTrigger: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    public var condition: TriggerCondition
    public var action: TriggerAction
    public var restorationPolicy: TriggerRestorationPolicy

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        condition: TriggerCondition,
        action: TriggerAction,
        restorationPolicy: TriggerRestorationPolicy = .keepApplied
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.condition = condition
        self.action = action
        self.restorationPolicy = restorationPolicy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Trigger"
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let decodedCondition = try c.decode(TriggerCondition.self, forKey: .condition)
        switch decodedCondition {
        case .batteryBelow(let pct):
            self.condition = .batteryBelow(percent: min(max(pct, 5), 95))
        case .timeSchedule(let start, let end):
            self.condition = .timeSchedule(
                startMinutes: min(max(start, 0), 1439),
                endMinutes: min(max(end, 0), 1439)
            )
        case .wifiSSID(let ssid):
            self.condition = .wifiSSID(ssid: String(ssid.prefix(64)))
        default:
            self.condition = decodedCondition
        }
        self.action = try c.decode(TriggerAction.self, forKey: .action)
        self.restorationPolicy = try c.decodeIfPresent(TriggerRestorationPolicy.self, forKey: .restorationPolicy) ?? .keepApplied
    }
}

private func clampFinite(_ value: Double, default defaultValue: Double, to range: ClosedRange<Double>) -> Double {
    guard value.isFinite else { return defaultValue }
    return min(max(value, range.lowerBound), range.upperBound)
}

public struct BarProfile: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var iconName: String
    public var itemSections: [String: MenuBarSection]
    public var itemOrder: [String]
    public var groups: [BarItemGroup]
    public static let autoCollapseDelayRange: ClosedRange<Double> = 2...120

    public var autoCollapseEnabled: Bool
    public var autoCollapseDelay: Double
    public var preferFloatingBar: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        iconName: String = "sparkles.rectangle.stack",
        itemSections: [String: MenuBarSection] = [:],
        itemOrder: [String] = [],
        groups: [BarItemGroup] = [],
        autoCollapseEnabled: Bool = true,
        autoCollapseDelay: Double = 10.0,
        preferFloatingBar: Bool = true
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.itemSections = itemSections
        self.itemOrder = itemOrder
        self.groups = groups
        self.autoCollapseEnabled = autoCollapseEnabled
        self.autoCollapseDelay = autoCollapseDelay
        self.preferFloatingBar = preferFloatingBar
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let rawName = try c.decodeIfPresent(String.self, forKey: .name) ?? "Profile"
        self.name = String(rawName.prefix(64))
        self.iconName = try c.decodeIfPresent(String.self, forKey: .iconName) ?? "sparkles.rectangle.stack"
        self.itemSections = try c.decodeIfPresent([String: MenuBarSection].self, forKey: .itemSections) ?? [:]
        self.itemOrder = try c.decodeIfPresent([String].self, forKey: .itemOrder) ?? []
        self.groups = try c.decodeIfPresent([BarItemGroup].self, forKey: .groups) ?? []
        self.autoCollapseEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoCollapseEnabled) ?? true
        let rawDelay = try c.decodeIfPresent(Double.self, forKey: .autoCollapseDelay) ?? 10.0
        self.autoCollapseDelay = clampFinite(rawDelay, default: 10.0, to: Self.autoCollapseDelayRange)
        self.preferFloatingBar = try c.decodeIfPresent(Bool.self, forKey: .preferFloatingBar) ?? true
    }

    public func sortItems(_ items: [MenuBarItemSnapshot]) -> [MenuBarItemSnapshot] {
        let rankByID: [String: Int] = Dictionary(
            itemOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        struct DecoratedItem {
            let item: MenuBarItemSnapshot
            let rank: Int?
            let baseID: String
            let ordinal: Int
        }
        let decorated = items.map { item -> DecoratedItem in
            let cid = item.key.canonicalID
            let split = MenuBarIdentityReconciler.splitMultiInstanceSuffix(cid)
            let baseID = split?.base ?? cid
            let rank = rankByID[cid] ?? (split != nil ? rankByID[baseID] : nil)
            let ordinal = (split?.rawOrdinal).flatMap { $0 >= 2 ? $0 : nil } ?? 1
            return DecoratedItem(item: item, rank: rank, baseID: baseID, ordinal: ordinal)
        }
        return decorated.sorted { lhs, rhs in
            switch (lhs.rank, rhs.rank) {
            case let (l?, r?) where l != r:
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                if lhs.baseID == rhs.baseID && lhs.ordinal != rhs.ordinal {
                    return lhs.ordinal < rhs.ordinal
                }
                if lhs.item.isOffscreen != rhs.item.isOffscreen {
                    return !lhs.item.isOffscreen
                }
                if !lhs.item.isOffscreen && !rhs.item.isOffscreen && abs(lhs.item.bounds.x - rhs.item.bounds.x) > 1.0 {
                    return lhs.item.bounds.x < rhs.item.bounds.x
                }
                let cmp = lhs.item.displayName.localizedCaseInsensitiveCompare(rhs.item.displayName)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return lhs.item.key.canonicalID < rhs.item.key.canonicalID
            }
        }.map(\.item)
    }

    public static func defaultProfiles(languageCode: String = "zh-Hans") -> [BarProfile] {
        let names: (String, String, String)
        switch languageCode {
        case "ja":
            names = ("シンプル日常", "集中 / プレゼン", "すべて展開")
        case "en":
            names = ("Clean Daily", "Focus / Presenting", "Show All")
        default:
            names = ("日常精简", "专注 / 演示模式", "全量展开")
        }
        return [
            BarProfile(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                name: names.0,
                iconName: "macwindow",
                itemSections: [:],
                autoCollapseEnabled: true,
                autoCollapseDelay: 10.0,
                preferFloatingBar: true
            ),
            BarProfile(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                name: names.1,
                iconName: "moon.stars.fill",
                itemSections: [:],
                autoCollapseEnabled: true,
                autoCollapseDelay: 5.0,
                preferFloatingBar: true
            ),
            BarProfile(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                name: names.2,
                iconName: "rectangle.3.group",
                itemSections: [:],
                autoCollapseEnabled: false,
                autoCollapseDelay: 20.0,
                preferFloatingBar: false
            )
        ]
    }
}

public enum ToppingSoundMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case customFile
    case silent

    public var id: String { rawValue }
}

public struct DouhuaBarSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var layoutMode: LayoutMode
    public var activeProfileId: UUID
    public var profiles: [BarProfile]
    public var spacers: [SpacerItemConfig]
    public var triggers: [AutomationTrigger]
    public var mainIconStyle: MainIconStyle
    public var customMainIconText: String
    public var hideMainStatusIcon: Bool
    public var primaryClickAction: PrimaryClickAction
    public var floatingBarTheme: FloatingBarTheme
    public var floatingBarTintHex: String
    public var floatingBarCornerRadius: Double
    public var floatingBarIconSize: Double
    public var menuBarStyling: MenuBarStylingConfig
    public var showForUpdates: ShowForUpdatesConfig
    public var enableOverflowProtection: Bool
    public var enableScreenCaptureSnapshots: Bool
    public var enableHoverTrigger: Bool
    public var hoverTriggerDelayMs: Int
    public var enableScrollTrigger: Bool
    public var startCollapsedOnLaunch: Bool
    public var commandBarHotkey: ShortcutKeyCombo
    public var toggleHiddenHotkey: ShortcutKeyCombo
    public var toggleFloatingBarHotkey: ShortcutKeyCombo
    public var toggleOrganizeHotkey: ShortcutKeyCombo
    public var toggleFocusModeHotkey: ShortcutKeyCombo
    public var menuBarQuickHideGesture: MenuBarQuickHideModifier
    public var enabledToppings: Set<ToppingIdentifier>
    public var showNotchIsland: Bool
    public var toppingSoundMode: ToppingSoundMode
    public var toppingSystemSoundName: String
    public var toppingCustomSoundPath: String
    public var toppingSoundVolume: Double
    public var dotfilesSyncEnabled: Bool
    public var hidingEngine: MacOS27HidingEngine {
        didSet {
            let shouldUseNative = (hidingEngine != .classicSpacer)
            if useNativeMacOS27Hiding != shouldUseNative {
                useNativeMacOS27Hiding = shouldUseNative
            }
        }
    }
    public var useNativeMacOS27Hiding: Bool {
        didSet {
            if !useNativeMacOS27Hiding {
                if hidingEngine != .classicSpacer {
                    hidingEngine = .classicSpacer
                }
            } else if hidingEngine == .classicSpacer {
                hidingEngine = .assessmentMode
            }
        }
    }
    public var hasMigratedToNativeMacOS27Default: Bool
    public var newItemsDefaultSection: MenuBarSection
    public var hideShownItemsWhenRevealingHidden: Bool
    public var itemClickCounts: [String: Int]
    public var hasCompletedOnboarding: Bool
    public var diagnosticCaptureEnabled: Bool
    public var emptyMenuBarClickMode: EmptyMenuBarClickMode
    public var showHiddenItemsOnBigScreen: Bool
    public var bigScreenMinWidth: Double
    public var autoFallbackToFloatingBarOnOverflow: Bool
    public var perItemHotkeys: [String: ShortcutKeyCombo]

    public static let hoverTriggerDelayRange: ClosedRange<Int> = 60...1000
    public static let bigScreenMinWidthRange: ClosedRange<Double> = 1440.0...5120.0

    public init(
        language: AppLanguage = .system,
        layoutMode: LayoutMode = .onDemand,
        activeProfileId: UUID,
        profiles: [BarProfile],
        spacers: [SpacerItemConfig] = [],
        triggers: [AutomationTrigger] = [],
        mainIconStyle: MainIconStyle = .ellipsis,
        customMainIconText: String = "豆",
        hideMainStatusIcon: Bool = false,
        primaryClickAction: PrimaryClickAction = .floatingBar,
        floatingBarTheme: FloatingBarTheme = .liquidGlassRegular,
        floatingBarTintHex: String = "#3B82F6",
        floatingBarCornerRadius: Double = 20,
        floatingBarIconSize: Double = 28,
        menuBarStyling: MenuBarStylingConfig = MenuBarStylingConfig(),
        showForUpdates: ShowForUpdatesConfig = ShowForUpdatesConfig(),
        enableOverflowProtection: Bool = true,
        enableScreenCaptureSnapshots: Bool = true,
        enableHoverTrigger: Bool = false,
        hoverTriggerDelayMs: Int = 250,
        enableScrollTrigger: Bool = true,
        startCollapsedOnLaunch: Bool = true,
        commandBarHotkey: ShortcutKeyCombo = .defaultCommandBar,
        toggleHiddenHotkey: ShortcutKeyCombo = .defaultToggleHidden,
        toggleFloatingBarHotkey: ShortcutKeyCombo = .defaultToggleFloatingBar,
        toggleOrganizeHotkey: ShortcutKeyCombo = .defaultToggleOrganize,
        toggleFocusModeHotkey: ShortcutKeyCombo = .defaultToggleFocusMode,
        menuBarQuickHideGesture: MenuBarQuickHideModifier = .optionRightClick,
        enabledToppings: Set<ToppingIdentifier> = [],
        showNotchIsland: Bool = true,
        toppingSoundMode: ToppingSoundMode = .system,
        toppingSystemSoundName: String = "Pop",
        toppingCustomSoundPath: String = "",
        toppingSoundVolume: Double = 0.85,
        dotfilesSyncEnabled: Bool = false,
        hidingEngine: MacOS27HidingEngine? = nil,
        useNativeMacOS27Hiding: Bool = true,
        hasMigratedToNativeMacOS27Default: Bool = true,
        newItemsDefaultSection: MenuBarSection = .alwaysShown,
        hideShownItemsWhenRevealingHidden: Bool = true,
        itemClickCounts: [String: Int] = [:],
        hasCompletedOnboarding: Bool = false,
        diagnosticCaptureEnabled: Bool = false,
        emptyMenuBarClickMode: EmptyMenuBarClickMode = .disabled,
        showHiddenItemsOnBigScreen: Bool = false,
        bigScreenMinWidth: Double = 1920.0,
        autoFallbackToFloatingBarOnOverflow: Bool = true,
        perItemHotkeys: [String: ShortcutKeyCombo] = [:]
    ) {
        self.language = language
        self.layoutMode = layoutMode
        self.activeProfileId = activeProfileId
        self.profiles = profiles
        self.spacers = spacers
        self.triggers = triggers
        self.mainIconStyle = mainIconStyle
        self.customMainIconText = customMainIconText
        self.hideMainStatusIcon = hideMainStatusIcon
        self.primaryClickAction = primaryClickAction
        self.floatingBarTheme = floatingBarTheme
        self.floatingBarTintHex = floatingBarTintHex
        self.floatingBarCornerRadius = floatingBarCornerRadius
        self.floatingBarIconSize = floatingBarIconSize
        self.menuBarStyling = menuBarStyling
        self.showForUpdates = showForUpdates
        self.enableOverflowProtection = enableOverflowProtection
        self.enableScreenCaptureSnapshots = enableScreenCaptureSnapshots
        self.enableHoverTrigger = enableHoverTrigger
        self.hoverTriggerDelayMs = min(max(hoverTriggerDelayMs, Self.hoverTriggerDelayRange.lowerBound), Self.hoverTriggerDelayRange.upperBound)
        self.enableScrollTrigger = enableScrollTrigger
        self.startCollapsedOnLaunch = startCollapsedOnLaunch
        self.commandBarHotkey = commandBarHotkey
        self.toggleHiddenHotkey = toggleHiddenHotkey
        self.toggleFloatingBarHotkey = toggleFloatingBarHotkey
        self.toggleOrganizeHotkey = toggleOrganizeHotkey
        self.toggleFocusModeHotkey = toggleFocusModeHotkey
        self.menuBarQuickHideGesture = menuBarQuickHideGesture
        self.enabledToppings = enabledToppings
        self.showNotchIsland = showNotchIsland
        self.toppingSoundMode = toppingSoundMode
        self.toppingSystemSoundName = toppingSystemSoundName
        self.toppingCustomSoundPath = toppingCustomSoundPath
        self.toppingSoundVolume = toppingSoundVolume
        self.dotfilesSyncEnabled = dotfilesSyncEnabled
        let resolvedEngine = hidingEngine ?? (useNativeMacOS27Hiding ? .assessmentMode : .classicSpacer)
        self.hidingEngine = resolvedEngine
        self.useNativeMacOS27Hiding = (resolvedEngine != .classicSpacer)
        self.hasMigratedToNativeMacOS27Default = hasMigratedToNativeMacOS27Default
        self.newItemsDefaultSection = (newItemsDefaultSection == .alwaysHidden) ? .hidden : newItemsDefaultSection
        self.hideShownItemsWhenRevealingHidden = hideShownItemsWhenRevealingHidden
        self.itemClickCounts = itemClickCounts
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.diagnosticCaptureEnabled = diagnosticCaptureEnabled
        self.emptyMenuBarClickMode = emptyMenuBarClickMode
        self.showHiddenItemsOnBigScreen = showHiddenItemsOnBigScreen
        self.bigScreenMinWidth = clampFinite(bigScreenMinWidth, default: 1920.0, to: Self.bigScreenMinWidthRange)
        self.autoFallbackToFloatingBarOnOverflow = autoFallbackToFloatingBarOnOverflow
        self.perItemHotkeys = perItemHotkeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try c.decodeIfPresent([BarProfile].self, forKey: .profiles) ?? []
        let profiles = decoded.isEmpty ? BarProfile.defaultProfiles() : decoded
        let activeID = try c.decodeIfPresent(UUID.self, forKey: .activeProfileId) ?? profiles[0].id

        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        self.layoutMode = try c.decodeIfPresent(LayoutMode.self, forKey: .layoutMode) ?? .onDemand
        self.profiles = profiles
        self.activeProfileId = profiles.contains(where: { $0.id == activeID })
            ? activeID
            : profiles[0].id
        let rawSpacers = try c.decodeIfPresent([SpacerItemConfig].self, forKey: .spacers) ?? []
        self.spacers = rawSpacers.prefix(5).map { spacer in
            var s = spacer
            s.width = clampFinite(s.width, default: 18, to: 8...80)
            s.customText = String(s.customText.prefix(8))
            return s
        }
        self.triggers = try c.decodeIfPresent([AutomationTrigger].self, forKey: .triggers) ?? []
        self.mainIconStyle = try c.decodeIfPresent(MainIconStyle.self, forKey: .mainIconStyle) ?? .ellipsis
        self.customMainIconText = String((try c.decodeIfPresent(String.self, forKey: .customMainIconText) ?? "豆").prefix(8))
        self.hideMainStatusIcon = try c.decodeIfPresent(Bool.self, forKey: .hideMainStatusIcon) ?? false
        self.primaryClickAction = try c.decodeIfPresent(PrimaryClickAction.self, forKey: .primaryClickAction) ?? .floatingBar
        self.floatingBarTheme = try c.decodeIfPresent(FloatingBarTheme.self, forKey: .floatingBarTheme) ?? .liquidGlassRegular
        self.floatingBarTintHex = try c.decodeIfPresent(String.self, forKey: .floatingBarTintHex) ?? "#3B82F6"
        self.floatingBarCornerRadius = clampFinite(try c.decodeIfPresent(Double.self, forKey: .floatingBarCornerRadius) ?? 20, default: 20, to: 8...26)
        self.floatingBarIconSize = clampFinite(try c.decodeIfPresent(Double.self, forKey: .floatingBarIconSize) ?? 28, default: 28, to: 20...42)
        var decodedStyling = try c.decodeIfPresent(MenuBarStylingConfig.self, forKey: .menuBarStyling) ?? MenuBarStylingConfig()
        decodedStyling.opacity = clampFinite(decodedStyling.opacity, default: 0.28, to: 0.08...0.75)
        decodedStyling.cornerRadius = clampFinite(decodedStyling.cornerRadius, default: 10, to: 4...16)
        decodedStyling.screenCornerRadius = clampFinite(decodedStyling.screenCornerRadius, default: 14.0, to: 6.0...28.0)
        self.menuBarStyling = decodedStyling
        var decodedUpdates = try c.decodeIfPresent(ShowForUpdatesConfig.self, forKey: .showForUpdates) ?? ShowForUpdatesConfig()
        decodedUpdates.revealSeconds = clampFinite(decodedUpdates.revealSeconds, default: 6.0, to: 2...60)
        decodedUpdates.visualDifferenceThresholdPercent = clampFinite(decodedUpdates.visualDifferenceThresholdPercent, default: 2.0, to: 0.5...25.0)
        self.showForUpdates = decodedUpdates
        self.enableOverflowProtection = try c.decodeIfPresent(Bool.self, forKey: .enableOverflowProtection) ?? true
        self.enableScreenCaptureSnapshots = try c.decodeIfPresent(Bool.self, forKey: .enableScreenCaptureSnapshots) ?? true
        self.enableHoverTrigger = try c.decodeIfPresent(Bool.self, forKey: .enableHoverTrigger) ?? false
        let rawHoverDelay = try c.decodeIfPresent(Int.self, forKey: .hoverTriggerDelayMs) ?? 250
        self.hoverTriggerDelayMs = min(max(rawHoverDelay, Self.hoverTriggerDelayRange.lowerBound), Self.hoverTriggerDelayRange.upperBound)
        self.enableScrollTrigger = try c.decodeIfPresent(Bool.self, forKey: .enableScrollTrigger) ?? true
        self.startCollapsedOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .startCollapsedOnLaunch) ?? true
        self.commandBarHotkey = try c.decodeIfPresent(ShortcutKeyCombo.self, forKey: .commandBarHotkey) ?? .defaultCommandBar
        self.toggleHiddenHotkey = try c.decodeIfPresent(ShortcutKeyCombo.self, forKey: .toggleHiddenHotkey) ?? .defaultToggleHidden
        self.toggleFloatingBarHotkey = try c.decodeIfPresent(ShortcutKeyCombo.self, forKey: .toggleFloatingBarHotkey) ?? .defaultToggleFloatingBar
        self.toggleOrganizeHotkey = try c.decodeIfPresent(ShortcutKeyCombo.self, forKey: .toggleOrganizeHotkey) ?? .defaultToggleOrganize
        self.toggleFocusModeHotkey = try c.decodeIfPresent(ShortcutKeyCombo.self, forKey: .toggleFocusModeHotkey) ?? .defaultToggleFocusMode
        self.menuBarQuickHideGesture = try c.decodeIfPresent(MenuBarQuickHideModifier.self, forKey: .menuBarQuickHideGesture) ?? .optionRightClick
        let rawToppings = try c.decodeIfPresent([String].self, forKey: .enabledToppings) ?? []
        self.enabledToppings = Set(rawToppings.compactMap(ToppingIdentifier.init(rawValue:)))
        self.showNotchIsland = try c.decodeIfPresent(Bool.self, forKey: .showNotchIsland) ?? true
        self.toppingSoundMode = try c.decodeIfPresent(ToppingSoundMode.self, forKey: .toppingSoundMode) ?? .system
        self.toppingSystemSoundName = try c.decodeIfPresent(String.self, forKey: .toppingSystemSoundName) ?? "Pop"
        self.toppingCustomSoundPath = try c.decodeIfPresent(String.self, forKey: .toppingCustomSoundPath) ?? ""
        self.toppingSoundVolume = clampFinite(try c.decodeIfPresent(Double.self, forKey: .toppingSoundVolume) ?? 0.85, default: 0.85, to: 0.05...1.0)
        self.dotfilesSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .dotfilesSyncEnabled) ?? false
        let legacyUseNative = try c.decodeIfPresent(Bool.self, forKey: .useNativeMacOS27Hiding)
        let explicitEngine = try c.decodeIfPresent(MacOS27HidingEngine.self, forKey: .hidingEngine)
        let decodedEngine: MacOS27HidingEngine
        if let explicitEngine {
            decodedEngine = explicitEngine
        } else if let legacyUseNative {
            decodedEngine = legacyUseNative ? .assessmentMode : .classicSpacer
        } else {
            decodedEngine = .assessmentMode
        }
        self.hidingEngine = decodedEngine
        self.useNativeMacOS27Hiding = (decodedEngine != .classicSpacer)
        self.hasMigratedToNativeMacOS27Default = try c.decodeIfPresent(Bool.self, forKey: .hasMigratedToNativeMacOS27Default) ?? false
        let decodedNewSection = try c.decodeIfPresent(MenuBarSection.self, forKey: .newItemsDefaultSection) ?? .alwaysShown
        self.newItemsDefaultSection = (decodedNewSection == .alwaysHidden) ? .hidden : decodedNewSection
        self.hideShownItemsWhenRevealingHidden = try c.decodeIfPresent(Bool.self, forKey: .hideShownItemsWhenRevealingHidden) ?? true
        self.itemClickCounts = try c.decodeIfPresent([String: Int].self, forKey: .itemClickCounts) ?? [:]
        self.hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        self.diagnosticCaptureEnabled = try c.decodeIfPresent(Bool.self, forKey: .diagnosticCaptureEnabled) ?? false
        self.emptyMenuBarClickMode = try c.decodeIfPresent(EmptyMenuBarClickMode.self, forKey: .emptyMenuBarClickMode) ?? .disabled
        self.showHiddenItemsOnBigScreen = try c.decodeIfPresent(Bool.self, forKey: .showHiddenItemsOnBigScreen) ?? false
        self.bigScreenMinWidth = clampFinite(try c.decodeIfPresent(Double.self, forKey: .bigScreenMinWidth) ?? 1920.0, default: 1920.0, to: Self.bigScreenMinWidthRange)
        self.autoFallbackToFloatingBarOnOverflow = try c.decodeIfPresent(Bool.self, forKey: .autoFallbackToFloatingBarOnOverflow) ?? true
        self.perItemHotkeys = try c.decodeIfPresent([String: ShortcutKeyCombo].self, forKey: .perItemHotkeys) ?? [:]
    }

    public static func defaultSettings(language: AppLanguage = .system) -> DouhuaBarSettings {
        let code = language.resolvedLanguageCode()
        let profiles = BarProfile.defaultProfiles(languageCode: code)
        let focusId = profiles[1].id
        let workId = profiles[0].id

        let t1Name: String
        let t2Name: String
        switch code {
        case "ja":
            t1Name = "プレゼン / 録画時に自動集中"
            t2Name = "バッテリー駆動時に省電力レイアウト"
        case "en":
            t1Name = "Auto Focus during Keynote"
            t2Name = "Switch to Clean Focus on Battery"
        default:
            t1Name = "演示 / 录屏自动极简"
            t2Name = "拔掉电源切换专注精简"
        }

        return DouhuaBarSettings(
            language: language,
            layoutMode: .onDemand,
            activeProfileId: workId,
            profiles: profiles,
            spacers: [
                SpacerItemConfig(isEnabled: false, style: .verticalLine, width: 16)
            ],
            triggers: [
                AutomationTrigger(
                    name: t1Name,
                    isEnabled: false,
                    condition: .frontmostApp(bundleIdentifier: "com.apple.iWork.Keynote", appName: "Keynote"),
                    action: .switchProfile(profileId: focusId)
                ),
                AutomationTrigger(
                    name: t2Name,
                    isEnabled: false,
                    condition: .batteryPower,
                    action: .switchProfile(profileId: focusId)
                )
            ]
        )
    }

    public var activeProfile: BarProfile {
        profiles.first(where: { $0.id == activeProfileId }) ?? profiles.first ?? BarProfile.defaultProfiles()[0]
    }
}

public struct DouhuaBarExportBundle: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var exportedAt: Date
    public var settings: DouhuaBarSettings

    public init(formatVersion: Int = 1, exportedAt: Date = Date(), settings: DouhuaBarSettings) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.settings = settings
    }
}

/// Normalizes volatile AX status bar strings (network speeds, unread badges, temperatures, clocks)
/// so status item canonical keys and section assignments remain invariant across scans.
public enum MenuBarTitleSanitizer {
    private static let badgeCounterRegex = try? NSRegularExpression(pattern: #"^\d{1,5}\+?$"#)
    private static let throughputRateRegex = try? NSRegularExpression(
        pattern: #"\d+(?:[.,]\d+)?\s*(?:b|kb|mb|gb|tb|kib|mib|gib|kbps|mbps|gbps)/s|\d+\s*(?:bps|kbps|mbps|gbps)\b"#,
        options: [.caseInsensitive]
    )
    private static let transferDirectionRegex = try? NSRegularExpression(
        pattern: #"(?:下载|上传|下行|上行|\b(?:download|upload|down|up)\b)\s*[:：]?\s*\d+"#,
        options: [.caseInsensitive]
    )
    private static let clockTimeRegex = try? NSRegularExpression(pattern: #"\b\d{1,2}:\d{2}(?::\d{2})?\b"#)
    private static let sensorMetricsRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:[-+]?\d+(?:[.,]\d+)?\s*(?:%|℃|℉|°C|°F|°|RPM|MHz|GHz|W|mW|mAh|ms)\s*[,/|·]?\s*)+$"#,
        options: [.caseInsensitive]
    )

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    /// Returns `true` when `raw` looks like live changing telemetry or an unread badge count
    /// rather than a stable app or menu item name.
    public static func isVolatileTelemetryTitle(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // 1. Pure numeric / badge counters (e.g. "2", "18", "99+")
        if matches(badgeCounterRegex, in: trimmed) {
            return true
        }

        // 2. Network / disk throughput or multi-direction transfer strings
        if matches(throughputRateRegex, in: trimmed) {
            return true
        }
        if matches(transferDirectionRegex, in: trimmed) {
            return true
        }

        // 3. Multiline strings containing digits (e.g. stacked throughput "0KB/s\n11KB/s")
        if (trimmed.contains("\n") || trimmed.contains("\r")),
           trimmed.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) {
            return true
        }

        // 4. Clocks & timers (e.g. "12:39", "22:21:05", "12月5日 12:39")
        if trimmed.count <= 40,
           matches(clockTimeRegex, in: trimmed) {
            return true
        }

        // 5. Pure sensor metrics (percentages, temperatures, RPM, frequencies, wattage)
        if matches(sensorMetricsRegex, in: trimmed) {
            return true
        }

        return false
    }

    /// Formats a volatile readout into a single-line compact badge suitable for Floating Bar / Command Bar subtitles.
    public static func compactTelemetrySummary(_ raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " · ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "" }
        if singleLine.count <= 26 {
            return singleLine
        }
        return String(singleLine.prefix(25)) + "…"
    }

    /// Migrates legacy unstable `canonicalID` keys persisted in older config files to stable keys.
    /// Returns `""` when the key represents a ghost internal object that should be removed.
    public static func canonicalMigrationTarget(forLegacyKey key: String) -> String? {
        let lowerKey = key.lowercased()
        if lowerKey == "com.apple.menubaragent::menubaragent" || lowerKey.hasPrefix("com.apple.menubaragent::") {
            return ""
        }
        if lowerKey.hasPrefix("com.apple.textinputmenuagent::") {
            let canonical = "com.apple.TextInputMenuAgent::TextInputMenuAgent.InputSource"
            return key == canonical ? nil : canonical
        }
        guard let sep = key.range(of: "::") else { return nil }
        let bundleID = String(key[..<sep.lowerBound])
        let token = String(key[sep.upperBound...])
        if token.contains("#") || !isVolatileTelemetryTitle(token) {
            return nil
        }
        let fallbackName: String
        switch bundleID.lowercased() {
        case "com.bjango.istatmenus.status":
            fallbackName = "iStat Menus Status"
        case "com.tencent.qq":
            fallbackName = "QQ"
        case "com.metacubex.clashx.meta":
            fallbackName = "ClashX Meta"
        default:
            let lastSeg = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
            fallbackName = lastSeg.isEmpty ? bundleID : lastSeg
        }
        return "\(bundleID)::\(fallbackName)"
    }
}

/// Parses macOS 27 `com.apple.MenuBar.plist` `TrailingItemPreferredPositions` keys
/// (following Bartender 7's `MenuBarAgentItemIDResolver` schema).
public enum MenuBarAgentPlistKeyParser {
    public struct ParsedKey: Equatable, Sendable {
        public let bundleIdentifier: String
        public let itemToken: String
        public let isSystemModule: Bool

        public init(bundleIdentifier: String, itemToken: String, isSystemModule: Bool) {
            self.bundleIdentifier = bundleIdentifier
            self.itemToken = itemToken
            self.isSystemModule = isSystemModule
        }
    }

    public static func parse(_ rawKey: String) -> ParsedKey? {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("widget-") else {
            return nil
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("status:") {
            let remainder = String(trimmed.dropFirst("status:".count))
            if let sep = remainder.range(of: "::") {
                let bid = String(remainder[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let token = String(remainder[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !bid.isEmpty else { return nil }
                return ParsedKey(bundleIdentifier: bid, itemToken: token, isSystemModule: false)
            }
            let parts = remainder.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let bid = parts.first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !bid.isEmpty else { return nil }
            let token = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return ParsedKey(bundleIdentifier: bid, itemToken: token, isSystemModule: false)
        }

        if lower.hasPrefix("module:") {
            let name = String(trimmed.dropFirst("module:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return ParsedKey(bundleIdentifier: "com.apple.controlcenter", itemToken: name, isSystemModule: true)
        }

        if let colon = trimmed.firstIndex(of: ":") {
            let prefix = String(trimmed[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let token = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard prefix.contains(".") else { return nil }
            return ParsedKey(bundleIdentifier: prefix, itemToken: token, isSystemModule: false)
        }

        return nil
    }
}

/// Detects macOS 27's native `<<` overflow indicator from Accessibility metadata
/// (following Bartender 7's `GoldenGateCrowdingMonitor` heuristic).
public enum MenuBarOverflowDetector {
    private static let chevronScalars = CharacterSet(charactersIn: "<‹«⟨❮◀\u{FE0E}>›»⟩❯▶")
    private static let expandedChevronScalars = CharacterSet(charactersIn: ">›»⟩❯▶\u{FE0E}")

    public static func isOverflowIndicatorMetadata(identifier: String, title: String, description: String) -> Bool {
        for raw in [identifier, title, description] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let folded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let compact = String(folded.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })

            if compact == "axoverflowbutton" {
                return true
            }
            if folded.contains("chevron") {
                return true
            }
            if folded.hasPrefix("menu-bar-overflow-indicator") {
                return true
            }
            if folded.contains("hidden menu bar items") && (folded.contains("show") || folded.contains("hide")) {
                return true
            }
            if compact.count >= 1 && compact.count <= 4 && compact.unicodeScalars.allSatisfy({ chevronScalars.contains($0) }) {
                return true
            }
        }
        return false
    }

    public static func isExpandedOverflowIndicatorMetadata(identifier: String, title: String, description: String) -> Bool {
        for raw in [identifier, title, description] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let folded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let compact = String(folded.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })

            if folded.contains("menu-bar-overflow-indicator-expanded") {
                return true
            }
            if folded.contains("hidden menu bar items") && folded.contains("hide") {
                return true
            }
            if compact.count >= 1 && compact.count <= 4
                && compact.unicodeScalars.allSatisfy({ expandedChevronScalars.contains($0) })
                && compact.unicodeScalars.contains(where: { $0 != "\u{FE0E}" }) {
                return true
            }
        }
        return false
    }
}

/// Reconciles single-status-item third-party bundles so stale alternate canonical keys
/// (e.g. `org.p0deje.Maccy::Maccy` vs `org.p0deje.Maccy::Maccy — 剪贴板历史记录`) never duplicate across sections.
public enum MenuBarIdentityReconciler {
    public struct Result: Equatable, Sendable {
        public let staleCachedKeysToDrop: Set<String>
        public let updatedSavedSections: [String: MenuBarSection]
        public let migratedSectionsForLiveKeys: [String: MenuBarSection]

        public init(
            staleCachedKeysToDrop: Set<String>,
            updatedSavedSections: [String: MenuBarSection],
            migratedSectionsForLiveKeys: [String: MenuBarSection]
        ) {
            self.staleCachedKeysToDrop = staleCachedKeysToDrop
            self.updatedSavedSections = updatedSavedSections
            self.migratedSectionsForLiveKeys = migratedSectionsForLiveKeys
        }
    }

    public static func splitMultiInstanceSuffix(_ canonicalID: String) -> (base: String, rawOrdinal: Int?)? {
        let utf8 = canonicalID.utf8
        guard utf8.count >= 6 else { return nil }
        var idx = utf8.endIndex
        var digitCount = 0
        while idx > utf8.startIndex {
            let prev = utf8.index(before: idx)
            let b = utf8[prev]
            if b >= 0x30 && b <= 0x39 {
                digitCount += 1
                idx = prev
            } else {
                break
            }
        }
        guard digitCount > 0 else { return nil }
        let marker = "#inst".utf8
        var mIdx = marker.endIndex
        var sIdx = idx
        while mIdx > marker.startIndex {
            guard sIdx > utf8.startIndex else { return nil }
            mIdx = marker.index(before: mIdx)
            sIdx = utf8.index(before: sIdx)
            if utf8[sIdx] != marker[mIdx] { return nil }
        }
        let base = String(canonicalID[..<sIdx])
        let digitsStr = String(canonicalID[idx...])
        return (base, Int(digitsStr))
    }

    public static func isMultiInstanceCanonicalID(_ canonicalID: String) -> Bool {
        splitMultiInstanceSuffix(canonicalID) != nil
    }

    public static func baseCanonicalID(strippingInstanceSuffixFrom canonicalID: String) -> String {
        splitMultiInstanceSuffix(canonicalID)?.base ?? canonicalID
    }

    public static func instanceOrdinal(fromCanonicalID canonicalID: String) -> Int? {
        guard let value = splitMultiInstanceSuffix(canonicalID)?.rawOrdinal, value >= 2 else { return nil }
        return value
    }

    public static func isMultiSlotCanonicalID(_ canonicalID: String) -> Bool {
        canonicalID.contains("#slot") || canonicalID.contains("#win") || isMultiInstanceCanonicalID(canonicalID)
    }

    public static func bundleIdentifier(fromCanonicalID canonicalID: String) -> String {
        if let sep = canonicalID.range(of: "::") {
            return String(canonicalID[..<sep.lowerBound])
        }
        return canonicalID
    }

    public static func reconcileSingleIconBundleDuplicates(
        liveKeysByBundle: [String: [String]],
        cachedKeys: [String],
        savedSections: [String: MenuBarSection],
        excludedSystemBundles: Set<String>
    ) -> Result {
        var staleCachedKeys = Set<String>()
        var updatedSaved = savedSections
        var migratedLive: [String: MenuBarSection] = [:]

        let excludedLower = Set(excludedSystemBundles.map { $0.lowercased() })
        for (bundleID, liveKeys) in liveKeysByBundle {
            guard !bundleID.isEmpty,
                  !excludedLower.contains(bundleID.lowercased()),
                  !AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: bundleID),
                  liveKeys.count == 1,
                  let liveKey = liveKeys.first,
                  !isMultiSlotCanonicalID(liveKey) else {
                continue
            }

            for cachedKey in cachedKeys where cachedKey != liveKey && !isMultiSlotCanonicalID(cachedKey) {
                if bundleIdentifier(fromCanonicalID: cachedKey).caseInsensitiveCompare(bundleID) == .orderedSame {
                    staleCachedKeys.insert(cachedKey)
                }
            }

            let matchingAltSavedKeys = updatedSaved.keys.filter { savedKey in
                savedKey != liveKey
                    && !isMultiSlotCanonicalID(savedKey)
                    && bundleIdentifier(fromCanonicalID: savedKey).caseInsensitiveCompare(bundleID) == .orderedSame
            }.sorted()

            if !matchingAltSavedKeys.isEmpty {
                if updatedSaved[liveKey] == nil {
                    for altKey in matchingAltSavedKeys {
                        if let sec = updatedSaved[altKey] {
                            updatedSaved[liveKey] = sec
                            migratedLive[liveKey] = sec
                            break
                        }
                    }
                }
                for altKey in matchingAltSavedKeys {
                    updatedSaved.removeValue(forKey: altKey)
                }
            }
        }

        return Result(
            staleCachedKeysToDrop: staleCachedKeys,
            updatedSavedSections: updatedSaved,
            migratedSectionsForLiveKeys: migratedLive
        )
    }

    public static func inheritedSavedSection(
        forBundleID bundleID: String,
        canonicalID: String,
        in savedSections: [String: MenuBarSection],
        excludedSystemBundles: Set<String> = AppCompatibilityRegistry.additionalProtectedSystemBundleIDs
    ) -> MenuBarSection? {
        if let exact = savedSections[canonicalID] {
            return exact
        }
        let isMultiInst = isMultiInstanceCanonicalID(canonicalID)
        if isMultiInst {
            let baseKey = baseCanonicalID(strippingInstanceSuffixFrom: canonicalID)
            if let baseExact = savedSections[baseKey] {
                return baseExact
            }
        }
        guard !bundleID.isEmpty,
              !excludedSystemBundles.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }),
              !AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: bundleID) else {
            return nil
        }

        let isMultiSlotTarget = isMultiSlotCanonicalID(canonicalID)
        var sameBundleSections = Set<MenuBarSection>()
        for (savedKey, section) in savedSections {
            let savedBid = bundleIdentifier(fromCanonicalID: savedKey)
            guard !savedBid.isEmpty,
                  savedBid.caseInsensitiveCompare(bundleID) == .orderedSame else {
                continue
            }
            if isMultiSlotTarget && isMultiSlotCanonicalID(savedKey) {
                continue
            }
            sameBundleSections.insert(section)
        }

        if !sameBundleSections.isEmpty {
            if !sameBundleSections.contains(.alwaysShown) {
                return sameBundleSections.contains(.alwaysHidden) && sameBundleSections.count == 1
                    ? .alwaysHidden
                    : .hidden
            }
            if sameBundleSections.count == 1 && (!isMultiSlotTarget || isMultiInst) {
                return .alwaysShown
            }
            return nil
        }

        var companionSections = Set<MenuBarSection>()
        for (savedKey, section) in savedSections {
            let savedBid = bundleIdentifier(fromCanonicalID: savedKey)
            guard !savedBid.isEmpty, BundleIdentityMatcher.areRelated(bundleID, savedBid) else { continue }
            companionSections.insert(section)
        }
        guard !companionSections.isEmpty,
              !companionSections.contains(.alwaysShown) else {
            return nil
        }
        return companionSections.contains(.alwaysHidden) && companionSections.count == 1
            ? .alwaysHidden
            : .hidden
    }
}

/// Pure allowlist/concealment plan for macOS 27 MenuBarClientCore native hiding (`MBAssessmentModeConfiguration`).
public struct NativeHidingPlan: Equatable, Sendable {
    public let shouldRestrict: Bool
    public let allowedBundleIDs: [String]
    public let concealedBundleIDs: Set<String>

    public init(shouldRestrict: Bool, allowedBundleIDs: [String], concealedBundleIDs: Set<String>) {
        self.shouldRestrict = shouldRestrict
        self.allowedBundleIDs = allowedBundleIDs
        self.concealedBundleIDs = concealedBundleIDs
    }
}

public enum NativeHidingPlanner {
    public static let protectedBundleIDs: Set<String> = AppCompatibilityRegistry.additionalProtectedSystemBundleIDs

    public static func computePlan(
        ownBundleID: String?,
        runningBundleIDs: Set<String>,
        items: [MenuBarItemSnapshot],
        savedSections: [String: MenuBarSection],
        concealHidden: Bool,
        concealAlwaysHidden: Bool,
        temporaryRevealBundleIDs: Set<String>,
        extraAllowedBundleIDs: Set<String> = [],
        extraConcealedBundleIDs: Set<String> = [],
        concealShown: Bool = false
    ) -> NativeHidingPlan {
        guard concealShown || concealHidden || concealAlwaysHidden || !extraConcealedBundleIDs.isEmpty else {
            return NativeHidingPlan(shouldRestrict: false, allowedBundleIDs: [], concealedBundleIDs: [])
        }

        var systemAndProtectedBundles = protectedBundleIDs
        if let ownBundleID, !ownBundleID.isEmpty {
            systemAndProtectedBundles.insert(ownBundleID)
        }
        var systemBundlesFromItems = Set<String>()
        var alwaysShownBundles = Set<String>()
        for item in items {
            if item.isSystemItem {
                systemBundlesFromItems.insert(item.bundleIdentifier)
            }
            if item.section == .alwaysShown && !concealShown {
                alwaysShownBundles.insert(item.bundleIdentifier)
            }
        }
        systemAndProtectedBundles.formUnion(systemBundlesFromItems)

        let pinnedShownBundles = systemAndProtectedBundles
            .union(alwaysShownBundles)
            .union(extraAllowedBundleIDs)
        let pinnedShownLower = Set(pinnedShownBundles.map { $0.lowercased() })
        let extraAllowedLower = Set(extraAllowedBundleIDs.map { $0.lowercased() }.filter { !$0.isEmpty })
        let isExtraAllowed: (String) -> Bool = { bidLower in
            extraAllowedLower.contains(bidLower)
                || extraAllowedLower.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper($0, bidLower) })
        }
        let systemFromItemsLower = Set(systemBundlesFromItems.map { $0.lowercased() })

        var candidateConcealed = Set<String>()
        for item in items {
            let itemBidLower = item.bundleIdentifier.lowercased()
            guard !item.isSystemItem,
                  !pinnedShownLower.contains(itemBidLower),
                  !isExtraAllowed(itemBidLower),
                  !systemFromItemsLower.contains(itemBidLower) else {
                continue
            }
            switch item.section {
            case .alwaysShown where concealShown:
                candidateConcealed.insert(item.bundleIdentifier)
            case .hidden where concealHidden:
                candidateConcealed.insert(item.bundleIdentifier)
            case .alwaysHidden where concealAlwaysHidden:
                candidateConcealed.insert(item.bundleIdentifier)
            default:
                break
            }
        }

        for (savedKey, section) in savedSections {
            let bid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: savedKey)
            let bidLower = bid.lowercased()
            let isRunningOrCompanionRunning = runningBundleIDs.contains {
                $0.caseInsensitiveCompare(bid) == .orderedSame || BundleIdentityMatcher.areRelated(bid, $0)
            }
            guard !bid.isEmpty,
                  !pinnedShownLower.contains(bidLower),
                  !isExtraAllowed(bidLower),
                  !systemFromItemsLower.contains(bidLower),
                  isRunningOrCompanionRunning else {
                continue
            }
            switch section {
            case .alwaysShown where concealShown:
                candidateConcealed.insert(bid)
            case .hidden where concealHidden:
                candidateConcealed.insert(bid)
            case .alwaysHidden where concealAlwaysHidden:
                candidateConcealed.insert(bid)
            default:
                break
            }
        }

        let isTempRevealed: (String) -> Bool = { bid in
            temporaryRevealBundleIDs.contains {
                $0.caseInsensitiveCompare(bid) == .orderedSame || BundleIdentityMatcher.areRelated(bid, $0)
            }
        }

        let systemAndProtectedLower = Set(systemAndProtectedBundles.map { $0.lowercased() })
        let overflowConcealed = extraConcealedBundleIDs
            .filter {
                let lower = $0.lowercased()
                return !$0.isEmpty
                    && !systemAndProtectedLower.contains(lower)
                    && !isExtraAllowed(lower)
                    && !isTempRevealed($0)
            }

        let effectiveConcealed = candidateConcealed
            .union(overflowConcealed)
            .filter { !isTempRevealed($0) }
        guard !effectiveConcealed.isEmpty else {
            return NativeHidingPlan(shouldRestrict: false, allowedBundleIDs: [], concealedBundleIDs: [])
        }

        var allowed = runningBundleIDs
            .union(items.map(\.bundleIdentifier).filter { !$0.isEmpty })
            .union(protectedBundleIDs)
            .union(temporaryRevealBundleIDs)
            .union(extraAllowedBundleIDs)
        for savedKey in savedSections.keys {
            let bid = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: savedKey)
            if !bid.isEmpty && isExtraAllowed(bid.lowercased()) {
                allowed.insert(bid)
            }
        }
        if let ownBundleID, !ownBundleID.isEmpty {
            allowed.insert(ownBundleID)
        }
        let concealedLower = Set(effectiveConcealed.map { $0.lowercased() })
        allowed = allowed.filter { !concealedLower.contains($0.lowercased()) }

        return NativeHidingPlan(
            shouldRestrict: true,
            allowedBundleIDs: allowed.sorted(),
            concealedBundleIDs: effectiveConcealed
        )
    }
}

public enum GlyphArtifactValidator {
    /// Rejects asymmetric solid edge slivers caused by macOS 27 notch / overflow clipping
    /// (e.g. a white vertical half-pill flush against x=0 or x=width-1 with empty opposite half).
    public static func isClippedEdgeSliver(
        foregroundMinX: Int,
        foregroundMaxX: Int,
        foregroundCount: Int,
        foregroundMinY: Int,
        foregroundMaxY: Int,
        width: Int,
        height: Int
    ) -> Bool {
        guard width >= 8, height >= 8, foregroundCount > 0, foregroundMaxX >= foregroundMinX, foregroundMaxY >= foregroundMinY else {
            return false
        }
        let fgW = foregroundMaxX - foregroundMinX + 1
        let fgH = foregroundMaxY - foregroundMinY + 1
        let boxArea = max(1, fgW * fgH)
        let fillRatio = Double(foregroundCount) / Double(boxArea)
        let touchesLeftOnly = (foregroundMinX <= 1) && (Double(foregroundMaxX) < Double(width) * 0.45)
        let touchesRightOnly = (foregroundMaxX >= width - 2) && (Double(foregroundMinX) > Double(width) * 0.55)
        guard touchesLeftOnly || touchesRightOnly else {
            return false
        }
        return Double(fgH) >= Double(height) * 0.55 && fillRatio >= 0.62
    }

    /// Rejects shifted menu bar crops that slice through a neighboring icon at x=0 or x=width-1
    /// (e.g. `[half WeChat | gap | Maccy]` or `[sliver | gap | QQ]` produced during macOS 27 overflow shifts).
    public static func isNeighborContaminatedEdgeCrop(
        width: Int,
        height: Int,
        columnForegroundCounts: [Int],
        leftEdgeForegroundCount: Int,
        rightEdgeForegroundCount: Int
    ) -> Bool {
        guard width >= 16,
              width <= 120,
              height >= 16,
              columnForegroundCounts.count == width else {
            return false
        }

        let edgeCutThreshold = max(3, height / 6)
        let hasCutEdge = leftEdgeForegroundCount >= edgeCutThreshold
            || rightEdgeForegroundCount >= edgeCutThreshold

        // Condition B: severe border slice on a single-icon frame.
        let severeThreshold = Int(Double(height) * 0.38)
        if width <= 84
            && (leftEdgeForegroundCount >= severeThreshold || rightEdgeForegroundCount >= severeThreshold) {
            return true
        }

        // Condition A: border slice + disconnected second blob separated by an empty vertical column gap (>= 3 inactive columns).
        if hasCutEdge {
            var runs: [ClosedRange<Int>] = []
            var runStart: Int?
            for (x, colCount) in columnForegroundCounts.enumerated() {
                if colCount >= 2 {
                    if runStart == nil {
                        runStart = x
                    }
                } else if let start = runStart {
                    if x - start >= 2 {
                        runs.append(start...(x - 1))
                    }
                    runStart = nil
                }
            }
            if let start = runStart, width - start >= 2 {
                runs.append(start...(width - 1))
            }

            if runs.count >= 2 {
                var distinctRunCount = 1
                var prevEnd = runs[0].upperBound
                for run in runs.dropFirst() {
                    let gap = run.lowerBound - prevEnd - 1
                    if gap >= 3 {
                        distinctRunCount += 1
                        if distinctRunCount >= 2 {
                            return true
                        }
                    }
                    prevEnd = run.upperBound
                }
            }
        }

        return false
    }
}

/// Classifies macOS 27.3+ MenuBarAgent Live Activity pills (e.g. `AXVisualSupportAgent` / ActivityKit pills)
/// and their expanded popover/sheet children so menu bar scanning, overflow protection, and snapshot capture
/// never misinterpret expanded Live Activity UI as real menu bar status items.
public enum MenuBarLiveActivityClassifier {
    public static let defaultMenuBarMaxHeight: Double = 46.0
    public static let defaultCompactPillMaxWidth: Double = 110.0

    /// Position-invariant signature for Live Activity state transitions.
    /// Excludes horizontal `minX` so shifting compact pills when menu bar icons expand/collapse
    /// does not falsely trigger a transition lockout.
    public static func stateSignature(isExpanded: Bool, compactFrames: [CGRect]) -> String {
        let widthBuckets = compactFrames
            .map { "\(Int(($0.width / 8.0).rounded()))" }
            .sorted()
            .joined(separator: ",")
        return "\(isExpanded)|\(widthBuckets)"
    }

    public static func isLiveActivityMetadata(subrole: String, identifier: String) -> Bool {
        if subrole.caseInsensitiveCompare("AXLiveActivity") == .orderedSame {
            return true
        }
        let idLower = identifier.lowercased()
        if idLower.contains("controlcenter")
            || idLower.contains("bento")
            || idLower.contains("clock")
            || idLower.contains("siri")
            || idLower.contains("spotlight")
            || idLower.contains("menuextra")
            || idLower.contains("overflow") {
            return false
        }
        return idLower.hasPrefix("live-activity")
            || idLower.contains("liveactivity")
            || idLower.contains("live_activity")
            || idLower.contains("visualsupport")
            || idLower.contains("remotecontrol")
            || idLower.contains("computeruse")
            || idLower.contains("automation")
            || idLower.contains("nowplaying")
            || idLower.contains("mediaremote")
            || idLower.contains("dynamicisland")
            || idLower.contains("activitypill")
    }

    public static func localTopOffsetY(for frame: CGRect, screenQuartzFrames: [CGRect]) -> Double {
        guard !screenQuartzFrames.isEmpty else {
            return Double(frame.minY)
        }
        let xMatched = screenQuartzFrames.filter { q in
            q.minX - 2.0 <= frame.midX && frame.midX <= q.maxX + 2.0
        }
        if let topBandScreen = xMatched.first(where: { q in
            q.minY - 16.0 <= frame.midY && frame.midY <= q.minY + 96.0
        }) {
            return Double(frame.minY - topBandScreen.minY)
        }
        if let containingScreen = xMatched.first(where: { q in
            q.minY - 16.0 <= frame.midY && frame.midY <= q.maxY + 16.0
        }) {
            return Double(frame.minY - containingScreen.minY)
        }
        if let nearestScreen = xMatched.min(by: { abs(frame.minY - $0.minY) < abs(frame.minY - $1.minY) }) {
            return Double(frame.minY - nearestScreen.minY)
        }
        return Double(frame.minY)
    }

    public static func isExpandedLiveActivityOrPopover(
        role: String,
        subrole: String,
        identifier: String,
        frame: CGRect,
        menuBarMaxHeight: Double = defaultMenuBarMaxHeight,
        compactPillMaxWidth: Double = defaultCompactPillMaxWidth,
        screenQuartzFrames: [CGRect] = []
    ) -> Bool {
        let roleLower = role.lowercased()
        let idLower = identifier.lowercased()
        if roleLower == "axpopover" || roleLower == "axsheet" || idLower.contains("popover") {
            return true
        }
        if isLiveActivityMetadata(subrole: subrole, identifier: identifier) {
            if Double(frame.width) > compactPillMaxWidth || Double(frame.height) > menuBarMaxHeight {
                return true
            }
        }
        // Any child/container under MenuBarAgent positioned below the top menu bar band with popover-like height.
        let localY = localTopOffsetY(for: frame, screenQuartzFrames: screenQuartzFrames)
        if localY >= 38.0 && Double(frame.height) > menuBarMaxHeight {
            return true
        }
        return false
    }

    public static func shouldSkipMenuBarAgentLeaf(
        role: String,
        subrole: String,
        identifier: String,
        title: String = "",
        description: String = "",
        frame: CGRect,
        menuBarMaxHeight: Double = defaultMenuBarMaxHeight,
        screenQuartzFrames: [CGRect] = []
    ) -> Bool {
        if isExpandedLiveActivityOrPopover(
            role: role,
            subrole: subrole,
            identifier: identifier,
            frame: frame,
            menuBarMaxHeight: menuBarMaxHeight,
            screenQuartzFrames: screenQuartzFrames
        ) {
            return true
        }
        // Real MenuBarAgent status items (and the native `<<` overflow chevron AXButton)
        // sit in the top menu bar band (localY in -12..<38, height <= 46).
        let localY = localTopOffsetY(for: frame, screenQuartzFrames: screenQuartzFrames)
        if localY < -12.0 || localY >= 38.0 || Double(frame.height) > menuBarMaxHeight {
            return true
        }
        if MenuBarOverflowDetector.isOverflowIndicatorMetadata(
            identifier: identifier,
            title: title,
            description: description
        ) {
            return false
        }
        // Keep in-band AXButton elements so macOS 27.3's native overflow indicator button is never filtered out.
        if role == "AXButton" {
            return false
        }
        if !role.isEmpty
            && role != "AXMenuBarItem"
            && subrole != "AXMenuExtra"
            && !isLiveActivityMetadata(subrole: subrole, identifier: identifier) {
            return true
        }
        return false
    }
}

/// Normalizes dynamic menu bar visual signatures so live telemetry counters (network speeds, CPU %,
/// clock seconds) do not invalidate snapshot caches every few seconds, while real state/width changes still do.
public enum MenuBarVisualSignatureNormalizer {
    public static func normalizeDynamicNumbers(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var result = ""
        result.reserveCapacity(text.count)
        var inNumber = false
        for scalar in text.unicodeScalars {
            if CharacterSet.decimalDigits.contains(scalar) {
                if !inNumber {
                    result.append("#")
                    inNumber = true
                }
            } else if inNumber && (scalar == "." || scalar == "," || scalar == ":") {
                // Absorb decimal separators and time colons inside numeric telemetry runs.
                continue
            } else {
                inNumber = false
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    public static func normalizedSignature(title: String, description: String, width: Double) -> String {
        let normTitle = normalizeDynamicNumbers(title)
        let normDesc = normalizeDynamicNumbers(description)
        let quantizedWidth = Int((width / 4.0).rounded()) * 4
        return "\(normTitle)|\(normDesc)|\(quantizedWidth)"
    }
}

/// Captures Bartender 7's `MenuBarSnapshotCaptureSafety` strip-capture rules for macOS 27.
public enum MenuBarSnapshotCaptureSafety {
    public enum StripCaptureDecision: Equatable, Sendable {
        case allowAll
        case allowUncachedRightOfOverflowOnly
        case allowUncachedTargetedCompatOnly
        case blockAll
    }

    public static func evaluateStripCaptureSafety(
        sawOverflowIndicator: Bool,
        isOverflowExpanded: Bool,
        isAllExpandedForOrganizing: Bool,
        allowUncachedDuringOverflow: Bool,
        allowTargetedCompatDuringExpandedOverflow: Bool = false,
        isLiveActivityExpanded: Bool = false,
        isLiveActivityTransitioning: Bool = false
    ) -> StripCaptureDecision {
        if isLiveActivityExpanded || isLiveActivityTransitioning {
            return .blockAll
        }
        if isOverflowExpanded {
            return allowTargetedCompatDuringExpandedOverflow ? .allowUncachedTargetedCompatOnly : .blockAll
        }
        if isAllExpandedForOrganizing && sawOverflowIndicator {
            return .blockAll
        }
        if sawOverflowIndicator {
            return allowUncachedDuringOverflow ? .allowUncachedRightOfOverflowOnly : .blockAll
        }
        return .allowAll
    }
}

/// Shared width & height sizing math for the Liquid Glass Floating Bar strip and its panel container
/// so trailing glyphs never clip or truncate inside ScrollView regardless of item count or theme.
public enum FloatingBarLayoutMetrics {
    public static func glyphHeight(iconSize: Double) -> Double {
        max(20.0, min(26.0, iconSize * 0.80))
    }

    public static func slotWidth(
        snapshotWidth: Double?,
        snapshotHeight: Double?,
        glyphHeight: Double
    ) -> Double {
        if let w = snapshotWidth, let h = snapshotHeight, h > 1.0 {
            let ratio = w / h
            return min(130.0, max(24.0, glyphHeight * ratio)) + 10.0
        }
        return max(28.0, glyphHeight + 10.0)
    }

    public static func panelWidth(
        slotWidths: [Double],
        utilityButtonCount: Int,
        screenVisibleWidth: Double
    ) -> Double {
        let itemsWidth: Double
        if slotWidths.isEmpty {
            itemsWidth = 130.0
        } else {
            let sum = slotWidths.reduce(0.0, +)
            let gaps = Double(max(0, slotWidths.count - 1)) * 3.0
            itemsWidth = sum + gaps + 6.0 // 3pt horizontal inset on both ends of scroll content
        }
        let buttonCount = max(1, utilityButtonCount)
        let utilityClusterWidth = Double(buttonCount) * 24.0 + Double(max(0, buttonCount - 1)) * 5.0
        // divider (1pt) + 2*HStack spacing (16pt) + outer horizontal padding (24pt) + Liquid Glass safety buffer (10pt)
        let chromeWidth = utilityClusterWidth + 51.0
        let raw = max(220.0, itemsWidth + chromeWidth)
        return min(raw, max(220.0, screenVisibleWidth - 28.0))
    }
}

/// Locale-agnostic fallback SF Symbol resolver when Screen Recording permission is unavailable
/// to capture the live system Focus glyph pixel-for-pixel.
public enum SystemFocusIconResolver {
    public static func fallbackSymbolName(title: String, description: String) -> String {
        let combined = "\(title) \(description)".lowercased()
        if combined.contains("sleep") || combined.contains("睡眠") || combined.contains("おやすみ") || combined.contains("就寝") {
            return "bed.double.fill"
        }
        if combined.contains("work") || combined.contains("工作") || combined.contains("仕事") {
            return "person.crop.square.fill"
        }
        if combined.contains("personal") || combined.contains("个人") || combined.contains("パーソナル") {
            return "person.fill"
        }
        if combined.contains("driv") || combined.contains("驾驶") || combined.contains("運転") {
            return "car.fill"
        }
        if combined.contains("gam") || combined.contains("游戏") || combined.contains("ゲーム") {
            return "gamecontroller.fill"
        }
        if combined.contains("read") || combined.contains("阅读") || combined.contains("読書") {
            return "book.fill"
        }
        if combined.contains("fitness") || combined.contains("健身") || combined.contains("フィットネス") || combined.contains("workout") {
            return "figure.run"
        }
        if combined.contains("mindful") || combined.contains("正念") || combined.contains("マインドフルネス") {
            return "figure.mind.and.body"
        }
        return "moon.fill"
    }
}

/// Bartender 7 GoldenGateAutomaticOverflowManager / CrowdingLayoutEngine equivalent:
/// dynamically conceals lower-priority leftmost third-party bundles via MenuBarClientCore when
/// notch/menu-bar width runs tight so `<<` never swallows newly launched apps.
public enum NativeOverflowPlanner {
    private static func sectionRank(_ section: MenuBarSection, preferConcealingShownBeforeHidden: Bool) -> Int {
        switch section {
        case .alwaysHidden:
            return 0
        case .hidden:
            return preferConcealingShownBeforeHidden ? 2 : 1
        case .alwaysShown:
            return preferConcealingShownBeforeHidden ? 1 : 2
        }
    }

    /// Computes the effective left barrier X on a screen's status-item lane.
    /// On macOS 27.3, compact Live Activity / automation / media capsules do not anchor to the notch;
    /// MenuBarAgent right-packs them immediately to the left of the leftmost visible status item.
    /// Treating a capsule's current `maxX` as an immovable wall makes `leftmostStatusItemX - leftBarrierX`
    /// permanently ~8pt regardless of empty space to the left of the capsules, causing a cascading
    /// false-overflow loop. Instead, start from the immovable left wall (`max(screenMinX, notchRightX, appMenuRight)`)
    /// and add the merged horizontal width (plus `pillInterItemGap`) of compact capsules sitting between
    /// that immovable wall and `referenceRightX` (the leftmost status item's `minX`, or `screenMaxX` if none).
    public static func computeEffectiveLeftBarrierX(
        screenMinX: Double,
        screenMaxX: Double?,
        notchRightX: Double?,
        frontmostAppMenuRightX: Double?,
        liveActivityFramesOnScreen: [CGRect],
        referenceRightX: Double? = nil,
        pillInterItemGap: Double = 6.0
    ) -> Double? {
        var immovableWall = screenMinX
        if let notchRightX {
            immovableWall = max(immovableWall, notchRightX)
        }
        if let appMenuRight = frontmostAppMenuRightX,
           appMenuRight >= screenMinX && appMenuRight <= (screenMaxX ?? appMenuRight) {
            immovableWall = max(immovableWall, appMenuRight)
        }

        let upperBoundX = referenceRightX ?? screenMaxX ?? Double.greatestFiniteMagnitude
        var intervals: [(start: Double, end: Double)] = []
        for frame in liveActivityFramesOnScreen where frame.width > 1.0 {
            let rawMinX = Double(frame.minX)
            let rawMaxX = Double(frame.maxX)
            guard rawMaxX > immovableWall + 1.0, rawMinX < upperBoundX - 1.0 else {
                continue
            }
            let clampedStart = max(immovableWall, rawMinX)
            let clampedEnd = min(upperBoundX, rawMaxX)
            if clampedEnd - clampedStart > 1.0 {
                intervals.append((clampedStart, clampedEnd))
            }
        }
        intervals.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }
        var merged: [(start: Double, end: Double)] = []
        for interval in intervals {
            if let last = merged.last, interval.start <= last.end + 1.0 {
                merged[merged.count - 1].end = max(last.end, interval.end)
            } else {
                merged.append(interval)
            }
        }

        let occupiedByPills = merged.reduce(0.0) { partial, span in
            partial + (span.end - span.start) + max(0.0, pillInterItemGap)
        }
        var barrier = immovableWall + occupiedByPills
        if let screenMaxX {
            barrier = min(barrier, screenMaxX)
        }
        return barrier > screenMinX + 20.0 ? barrier : nil
    }

    public static func computeAutomaticOverflowBundles(
        visibleItems: [MenuBarItemSnapshot],
        allItems: [MenuBarItemSnapshot],
        sawSystemOverflowIndicator: Bool,
        leftBarrierX: Double?,
        screenMaxX: Double?,
        existingOverflowBundles: Set<String>,
        protectedBundleIDs: Set<String>,
        expectedIncomingItemWidth: Double = 0,
        perItemSpacingEstimate: Double = 10.0,
        preferConcealingShownBeforeHidden: Bool = false
    ) -> Set<String> {
        let allItemsByBundle = Dictionary(grouping: allItems, by: \.bundleIdentifier)
        let protectedLower = Set(protectedBundleIDs.map { $0.lowercased() })

        var result = Set(existingOverflowBundles.filter { bid in
            guard !bid.isEmpty,
                  !protectedLower.contains(bid.lowercased()),
                  let matches = allItemsByBundle[bid],
                  !matches.isEmpty,
                  !matches.contains(where: \.isSystemItem) else {
                return false
            }
            return true
        })

        let liveVisible = visibleItems.filter { !$0.isOffscreen && $0.bounds.width > 1.5 }
        var widthByBundle: [String: Double] = [:]
        var minXByBundle: [String: Double] = [:]
        var rankByBundle: [String: Int] = [:]
        var systemBundlesLower = Set<String>()

        for item in liveVisible {
            let bid = item.bundleIdentifier
            if item.isSystemItem {
                systemBundlesLower.insert(bid.lowercased())
            }
            let itemSpan = max(22.0, item.bounds.width) + perItemSpacingEstimate
            widthByBundle[bid, default: 0.0] += itemSpan
            minXByBundle[bid] = min(minXByBundle[bid] ?? item.bounds.x, item.bounds.x)
            let r = sectionRank(item.section, preferConcealingShownBeforeHidden: preferConcealingShownBeforeHidden)
            rankByBundle[bid] = min(rankByBundle[bid] ?? r, r)
        }

        let eligibleVictims = widthByBundle.keys.filter { bid in
            let lower = bid.lowercased()
            return !bid.isEmpty
                && !systemBundlesLower.contains(lower)
                && !protectedLower.contains(lower)
                && !result.contains(bid)
        }.sorted { lhs, rhs in
            let lAvoid = AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: lhs) ? 1 : 0
            let rAvoid = AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: rhs) ? 1 : 0
            if lAvoid != rAvoid { return lAvoid < rAvoid }
            let lRank = rankByBundle[lhs] ?? 2
            let rRank = rankByBundle[rhs] ?? 2
            if lRank != rRank { return lRank < rRank }
            let lX = minXByBundle[lhs] ?? Double.greatestFiniteMagnitude
            let rX = minXByBundle[rhs] ?? Double.greatestFiniteMagnitude
            if lX != rX { return lX < rX }
            return lhs < rhs
        }

        let remainingSpace: Double? = {
            guard let leftBarrier = leftBarrierX else { return nil }
            if let leftmostX = liveVisible.map(\.bounds.x).min() {
                return leftmostX - leftBarrier
            }
            if let maxX = screenMaxX {
                return maxX - leftBarrier
            }
            return nil
        }()

        let incoming = max(0.0, expectedIncomingItemWidth)
        let enterMinRemaining = 12.0 + incoming
        let targetRemaining = 28.0 + incoming
        let restoreMinHeadroom = 24.0

        if var remaining = remainingSpace {
            let isCrowded = sawSystemOverflowIndicator || (remaining < enterMinRemaining)
            if isCrowded {
                var addedCount = 0
                for victim in eligibleVictims {
                    let shouldContinue = (remaining < targetRemaining) || (sawSystemOverflowIndicator && addedCount == 0)
                    guard shouldContinue else { break }
                    result.insert(victim)
                    remaining += (widthByBundle[victim] ?? (28.0 + perItemSpacingEstimate))
                    addedCount += 1
                    if sawSystemOverflowIndicator && addedCount >= 2 && remaining >= targetRemaining {
                        break
                    }
                }
            } else if !sawSystemOverflowIndicator && incoming <= 0 && !result.isEmpty {
                let restoreOrder = result.sorted { lhs, rhs in
                    let lItems = allItemsByBundle[lhs] ?? []
                    let rItems = allItemsByBundle[rhs] ?? []
                    let lRank = lItems.map { sectionRank($0.section, preferConcealingShownBeforeHidden: preferConcealingShownBeforeHidden) }.min() ?? 2
                    let rRank = rItems.map { sectionRank($0.section, preferConcealingShownBeforeHidden: preferConcealingShownBeforeHidden) }.min() ?? 2
                    if lRank != rRank { return lRank > rRank }
                    return lhs < rhs
                }
                for bid in restoreOrder {
                    let estimatedSpan = (allItemsByBundle[bid] ?? []).reduce(0.0) { partial, item in
                        let w = item.bounds.width > 2 ? max(22.0, item.bounds.width) : 28.0
                        return partial + w + perItemSpacingEstimate
                    }
                    let bundleSpan = max(28.0 + perItemSpacingEstimate, estimatedSpan)
                    if remaining - bundleSpan >= restoreMinHeadroom {
                        result.remove(bid)
                        remaining -= bundleSpan
                    }
                }
            }
        } else if sawSystemOverflowIndicator {
            for victim in eligibleVictims.prefix(2) {
                result.insert(victim)
            }
        }

        return result
    }

    public static func computeActivationYieldBundles(
        visibleItems: [MenuBarItemSnapshot],
        targetItem: MenuBarItemSnapshot,
        sawSystemOverflowIndicator: Bool,
        leftBarrierX: Double?,
        screenMaxX: Double?,
        protectedBundleIDs: Set<String>,
        ownBundleID: String?,
        perItemSpacingEstimate: Double = 10.0
    ) -> Set<String> {
        let liveVisible = visibleItems.filter { !$0.isOffscreen && $0.bounds.width > 1.5 }
        let neededWidth = max(36.0, min(96.0, targetItem.bounds.width > 2 ? targetItem.bounds.width : 32.0)) + 20.0

        let remainingSpace: Double? = {
            guard let barrier = leftBarrierX else { return nil }
            let rightEdge = liveVisible.map(\.bounds.x).min() ?? screenMaxX ?? barrier
            return rightEdge - barrier
        }()

        if !sawSystemOverflowIndicator {
            if remainingSpace == nil || (remainingSpace ?? 0) >= neededWidth {
                return []
            }
        }

        let protectedLower = Set(protectedBundleIDs.map { $0.lowercased() })
        let ownLower = ownBundleID?.lowercased()
        let targetLower = targetItem.bundleIdentifier.lowercased()
        var spanByBundle: [String: Double] = [:]
        var minXByBundle: [String: Double] = [:]
        for item in liveVisible {
            let bid = item.bundleIdentifier
            let bidLower = bid.lowercased()
            guard !bid.isEmpty,
                  !item.isSystemItem,
                  bidLower != targetLower,
                  bidLower != ownLower,
                  !protectedLower.contains(bidLower) else {
                continue
            }
            let itemSpan = max(22.0, item.bounds.width) + perItemSpacingEstimate
            spanByBundle[bid, default: 0.0] += itemSpan
            minXByBundle[bid] = min(minXByBundle[bid] ?? item.bounds.x, item.bounds.x)
        }

        let candidates = spanByBundle.keys.sorted { lhs, rhs in
            let lAvoid = AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: lhs) ? 1 : 0
            let rAvoid = AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: rhs) ? 1 : 0
            if lAvoid != rAvoid { return lAvoid < rAvoid }
            let lX = minXByBundle[lhs] ?? Double.greatestFiniteMagnitude
            let rX = minXByBundle[rhs] ?? Double.greatestFiniteMagnitude
            if lX != rX { return lX < rX }
            return lhs < rhs
        }

        var result = Set<String>()
        var freed = 0.0
        let startingSpace = remainingSpace ?? 0.0
        for candidate in candidates {
            if result.count >= 5 {
                break
            }
            let needAtLeastOneForOverflow = sawSystemOverflowIndicator && result.isEmpty
            if !needAtLeastOneForOverflow && (freed + startingSpace) >= neededWidth {
                break
            }
            result.insert(candidate)
            freed += spanByBundle[candidate] ?? (28.0 + perItemSpacingEstimate)
            if (freed + startingSpace) >= neededWidth && (!sawSystemOverflowIndicator || !result.isEmpty) {
                break
            }
        }

        return result
    }
}

public enum MenuBarClickKind: Sendable, Equatable {
    case left
    case right
}

public enum BundleIdentityMatcher {
    private static let genericVendorRoots: Set<String> = [
        "com.apple",
        "com.electron",
        "com.tencent",
        "com.google",
        "com.microsoft",
        "com.adobe",
        "com.jetbrains",
        "io.github",
        "com.github",
        "org.bitbucket",
        "gitlab.com"
    ]

    private static let hostingNamespaces: Set<String> = [
        "io.github",
        "com.github",
        "org.bitbucket",
        "gitlab.com"
    ]

    private static let companionSegmentTokens: Set<String> = [
        "helper",
        "launcher",
        "agent",
        "tray",
        "status",
        "menubar",
        "menu",
        "menubarapp",
        "statusitem",
        "daemon",
        "widget",
        "loginhelper",
        "xpc",
        "renderer",
        "gpu",
        "plugin"
    ]

    private static func isGenericRoot(_ lowerPrefix: String) -> Bool {
        let segments = lowerPrefix.split(separator: ".")
        if segments.count < 3 {
            return true
        }
        if lowerPrefix == "com.apple" || lowerPrefix.hasPrefix("com.apple.") || genericVendorRoots.contains(lowerPrefix) {
            return true
        }
        if segments.count == 3 {
            let firstTwo = "\(segments[0]).\(segments[1])"
            if hostingNamespaces.contains(firstTwo) {
                return true
            }
        }
        return false
    }

    private static func isCompanionSegment(_ segmentLower: String) -> Bool {
        companionSegmentTokens.contains(segmentLower) || segmentLower.hasPrefix("helper")
    }

    public static func parentBundleIdentifier(for bundleID: String) -> String? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.lowercased().hasPrefix("com.apple.") else {
            return nil
        }
        var components = trimmed.split(separator: ".")
        var strippedAny = false
        while components.count >= 4,
              let last = components.last,
              isCompanionSegment(String(last).lowercased()) {
            components.removeLast()
            strippedAny = true
        }
        guard strippedAny else { return nil }
        let candidate = components.joined(separator: ".")
        guard candidate.contains("."), !isGenericRoot(candidate.lowercased()) else {
            return nil
        }
        return candidate
    }

    /// Strict direct parent <-> companion-helper match (e.g. `com.electron.lark` <-> `com.electron.lark.helper`)
    /// that avoids conflating distinct 4-segment sibling status items from the same suite/vendor.
    public static func isDirectCompanionHelper(_ lhs: String, _ rhs: String) -> Bool {
        let l = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let r = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !l.isEmpty, !r.isEmpty,
              !l.hasPrefix("com.apple."), !r.hasPrefix("com.apple.") else {
            return false
        }
        if l == r {
            return true
        }
        func isChild(_ child: String, of parent: String) -> Bool {
            let parentSegments = parent.split(separator: ".")
            guard parentSegments.count >= 3,
                  !isGenericRoot(parent),
                  child.hasPrefix(parent + ".") else {
                return false
            }
            let suffix = child.dropFirst(parent.count + 1)
            let suffixSegments = suffix.split(separator: ".")
            guard !suffixSegments.isEmpty else {
                return false
            }
            return suffixSegments.allSatisfy { isCompanionSegment(String($0)) }
        }
        return isChild(l, of: r) || isChild(r, of: l)
    }

    public static func areRelated(_ lhs: String, _ rhs: String) -> Bool {
        let l = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let r = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !l.isEmpty, !r.isEmpty else { return false }
        if l == r {
            return true
        }
        if l.hasPrefix("com.apple.") || r.hasPrefix("com.apple.") {
            return false
        }
        return isDirectCompanionHelper(l, r)
    }
}

/// Filters process launch events so background system agents, `.appex`/`.xpc` extensions,
/// and unsaved `.prohibited` daemons never trigger menu bar catalog scans or screen captures.
public enum MenuBarLaunchFilter {
    public static let appleMenuBarHostBundleIDs: Set<String> = [
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.textinputmenuagent",
        "com.apple.focus"
    ]

    public static func shouldIgnoreLaunch(
        bundleIdentifier: String?,
        bundlePath: String?,
        isProhibitedPolicy: Bool,
        ownBundleIdentifier: String?,
        hasSavedRuleOrCompanion: Bool
    ) -> Bool {
        let trimmed = (bundleIdentifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return true
        }
        if let own = ownBundleIdentifier, !own.isEmpty,
           trimmed.caseInsensitiveCompare(own) == .orderedSame {
            return true
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("com.apple.") {
            return !appleMenuBarHostBundleIDs.contains(lower)
        }
        if let rawPath = bundlePath?.lowercased(), !rawPath.isEmpty {
            if rawPath.hasSuffix(".appex")
                || rawPath.contains(".appex/")
                || rawPath.hasSuffix(".xpc")
                || rawPath.contains(".xpc/") {
                return true
            }
        }
        if isProhibitedPolicy && !hasSavedRuleOrCompanion {
            return true
        }
        return false
    }
}
