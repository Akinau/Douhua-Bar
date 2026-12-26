import Foundation
import Testing
@testable import DouhuaBarCore

struct DouhuaBarCoreTests {

    @Test func persistenceRoundTripExportImportAndCorruptFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DouhuaBarTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("settings.json")
        let exportURL = tempDir.appendingPathComponent("export.json")
        let store = PersistenceStore(fileURL: fileURL)

        var settings = DouhuaBarSettings.defaultSettings(language: .ja)
        settings.layoutMode = .live
        settings.hideMainStatusIcon = true
        settings.mainIconStyle = .sliders
        settings.floatingBarTheme = .liquidGlassClear
        settings.menuBarStyling.isEnabled = true
        settings.menuBarStyling.style = .separatePills
        settings.enableScreenCaptureSnapshots = true
        settings.profiles[0].itemSections["com.example.vpn::VPN"] = .hidden

        try store.save(settings)
        let loaded = store.load()
        #expect(loaded == settings)

        try store.exportSettings(settings, to: exportURL)
        let imported = try store.importSettings(from: exportURL)
        #expect(imported == settings)

        try Data("not-valid-json".utf8).write(to: fileURL)
        let recovered = store.load()
        #expect(!recovered.profiles.isEmpty)
    }

    @Test func backwardsCompatibleDecodingWithMissingNewFields() throws {
        let minimalJSON = """
        {
          "activeProfileId": "11111111-1111-1111-1111-111111111111",
          "profiles": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "Legacy",
              "iconName": "macwindow",
              "itemSections": {},
              "autoCollapseEnabled": true,
              "autoCollapseDelay": 10.0,
              "preferFloatingBar": true
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: Data(minimalJSON.utf8))
        #expect(decoded.language == .system)
        #expect(decoded.layoutMode == .onDemand)
        #expect(decoded.hideMainStatusIcon == false)
        #expect(decoded.enableOverflowProtection == true)
        #expect(decoded.menuBarStyling.style == .separatePills)
        #expect(decoded.showForUpdates.isEnabled == false)
        #expect(decoded.enableHoverTrigger == false)
        #expect(decoded.toggleOrganizeHotkey == .defaultToggleOrganize)
        #expect(decoded.toggleFocusModeHotkey == .defaultToggleFocusMode)
        #expect(decoded.menuBarQuickHideGesture == .optionRightClick)
    }

    @Test func trilingualLocalizationResolution() {
        #expect(AppLanguage.system.resolvedLanguageCode(preferredLanguages: ["ja-JP", "en-US"]) == "ja")
        #expect(AppLanguage.system.resolvedLanguageCode(preferredLanguages: ["zh-Hans-CN", "en-US"]) == "zh-Hans")
        #expect(AppLanguage.system.resolvedLanguageCode(preferredLanguages: ["en-GB"]) == "en")
        #expect(AppLanguage.system.resolvedLanguageCode(preferredLanguages: ["fr-FR"]) == "en")

        let zh = L10n(language: .zhHans)
        let ja = L10n(language: .ja)
        let en = L10n(language: .en)

        #expect(zh.sectionTitle(.hidden) == "隐藏项目")
        #expect(ja.sectionTitle(.hidden) == "非表示の項目")
        #expect(en.sectionTitle(.hidden) == "Hidden Items")
    }

    @Test func layoutClassificationAcrossBoundaries() {
        let boundaries = DividerBoundaries(
            hiddenDividerMaxX: 1120,
            hiddenDividerMinX: 1102,
            alwaysHiddenDividerMaxX: 900,
            alwaysHiddenDividerMinX: 882,
            mainToggleMinX: 1125
        )

        let shown = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 1150, y: 0, width: 24, height: 24),
            boundaries: boundaries
        )
        #expect(shown.section == .alwaysShown)
        #expect(!shown.isOffscreen)

        let hidden = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 980, y: 0, width: 22, height: 24),
            boundaries: boundaries
        )
        #expect(hidden.section == .hidden)
        #expect(!hidden.isOffscreen)

        let alwaysHidden = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 780, y: 0, width: 22, height: 24),
            boundaries: boundaries
        )
        #expect(alwaysHidden.section == .alwaysHidden)
        #expect(!alwaysHidden.isOffscreen)

        let offscreenHidden = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: -500, y: 0, width: 24, height: 24),
            boundaries: boundaries,
            savedPreference: nil
        )
        #expect(offscreenHidden.section == .hidden)
        #expect(offscreenHidden.isOffscreen)

        let offscreenAlways = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: -500, y: 0, width: 24, height: 24),
            boundaries: boundaries,
            savedPreference: .alwaysHidden
        )
        #expect(offscreenAlways.section == .alwaysHidden)
        #expect(offscreenAlways.isOffscreen)
    }

    @Test func fuzzyRankingPrioritizesExactAndPrefixMatches() {
        let wifi = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.apple.controlcenter", itemTitle: "Wi-Fi"),
            displayName: "Wi-Fi",
            ownerName: "Control Center",
            bundleIdentifier: "com.apple.controlcenter",
            pid: 100,
            windowID: 1,
            bounds: CodableRect(x: 1200, y: 0, width: 24, height: 24),
            section: .alwaysShown
        )
        let docker = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.docker.docker", itemTitle: "Docker Desktop"),
            displayName: "Docker Desktop",
            ownerName: "Docker",
            bundleIdentifier: "com.docker.docker",
            pid: 101,
            windowID: 2,
            bounds: CodableRect(x: 900, y: 0, width: 24, height: 24),
            section: .hidden
        )
        let tailscale = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "io.tailscale.ipn.macos", itemTitle: "Tailscale"),
            displayName: "Tailscale",
            ownerName: "Tailscale",
            bundleIdentifier: "io.tailscale.ipn.macos",
            pid: 102,
            windowID: 3,
            bounds: CodableRect(x: 700, y: 0, width: 24, height: 24),
            section: .alwaysHidden
        )

        let emptyRanked = LayoutClassifier.rankItems([wifi, docker, tailscale], query: "")
        #expect(emptyRanked.map(\.displayName) == ["Docker Desktop", "Tailscale", "Wi-Fi"])

        let tailRanked = LayoutClassifier.rankItems([wifi, docker, tailscale], query: "tail")
        #expect(tailRanked.map(\.displayName) == ["Tailscale"])

        let subseqRanked = LayoutClassifier.rankItems([wifi, docker, tailscale], query: "dck")
        #expect(subseqRanked.map(\.displayName) == ["Docker Desktop"])
    }

    @Test func triggerEvaluatorOnlyFiresOnTransition() {
        let focusId = UUID()
        let triggers = [
            AutomationTrigger(
                name: "Battery Profile",
                isEnabled: true,
                condition: .batteryPower,
                action: .switchProfile(profileId: focusId)
            ),
            AutomationTrigger(
                name: "Disabled External Display",
                isEnabled: false,
                condition: .externalDisplayConnected,
                action: .revealHiddenSection
            ),
            AutomationTrigger(
                name: "Keynote Focus",
                isEnabled: true,
                condition: .frontmostApp(bundleIdentifier: "com.apple.iWork.Keynote", appName: "Keynote"),
                action: .collapseHiddenSection
            )
        ]

        let acCtx = SystemContextSnapshot(isOnBattery: false, isDarkMode: false, screenCount: 2, hasBuiltInDisplay: true)
        let batteryCtx = SystemContextSnapshot(isOnBattery: true, isDarkMode: false, screenCount: 2, hasBuiltInDisplay: true)

        let firstTransition = TriggerEvaluator.newlyActivatedTriggers(
            triggers: triggers,
            previous: acCtx,
            current: batteryCtx
        )
        #expect(firstTransition.map(\.name) == ["Battery Profile"])

        let steadyBattery = TriggerEvaluator.newlyActivatedTriggers(
            triggers: triggers,
            previous: batteryCtx,
            current: batteryCtx
        )
        #expect(steadyBattery.isEmpty)

        let keynoteCtx = SystemContextSnapshot(
            isOnBattery: true,
            isDarkMode: false,
            screenCount: 2,
            hasBuiltInDisplay: true,
            frontmostBundleIdentifier: "com.apple.iWork.Keynote",
            frontmostAppName: "Keynote"
        )
        let appFired = TriggerEvaluator.newlyActivatedTriggers(
            triggers: triggers,
            previous: batteryCtx,
            current: keynoteCtx
        )
        #expect(appFired.map(\.name) == ["Keynote Focus"])
    }

    @Test func shortcutDisplayFormatting() {
        #expect(ShortcutKeyCombo.defaultCommandBar.displayString == "⌥ Space")
        #expect(ShortcutKeyCombo.defaultToggleHidden.displayString == "⇧ ⌘ H")
    }

    @Test func spacingPresetsAndDisabledModuleLocalization() {
        #expect(MenuBarSpacingPreset.systemDefault.spacingPixels == nil)
        #expect(MenuBarSpacingPreset.compact.spacingPixels == 6)
        #expect(MenuBarSpacingPreset.tight.selectionPaddingPixels == 2)

        let zh = L10n(language: .zhHans)
        let ja = L10n(language: .ja)
        let en = L10n(language: .en)
        #expect(zh.disabledSystemModuleTitle("Bluetooth") == "蓝牙")
        #expect(ja.disabledSystemModuleTitle("Battery") == "バッテリー")
        #expect(en.disabledSystemModuleTitle("StageManager") == "Stage Manager")
        #expect(zh.moveLeftInSection == "向左移动一位")
        #expect(ja.moveRightInSection == "右へ移動")
    }

    @Test func chinesePinyinAndSubMenuRanking() {
        let bt = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.apple.controlcenter", itemTitle: "蓝牙"),
            displayName: "蓝牙",
            ownerName: "控制中心",
            bundleIdentifier: "com.apple.controlcenter",
            pid: 200,
            windowID: 10,
            bounds: CodableRect(x: 1100, y: 0, width: 24, height: 24),
            section: .hidden,
            semanticValue: "AirPods Pro"
        )
        let pinyinHits = LayoutClassifier.rankItems([bt], query: "ly")
        #expect(pinyinHits.count == 1)

        let sub = SubMenuActionNode(
            id: "1",
            itemCanonicalID: bt.key.canonicalID,
            ownerName: "控制中心",
            title: "连接 AirPods Pro",
            pathComponents: ["蓝牙", "连接 AirPods Pro"],
            depth: 1
        )
        let subHits = LayoutClassifier.rankSubMenuActions([sub], query: "lj")
        #expect(subHits.count == 1)
    }

    @Test func legacyToppingDecodingAndCoordinateSpaceAndSnapshots() throws {
        let legacyJSON = """
        {
          "enabledToppings": ["safeClipboard", "fileDropBowl"]
        }
        """
        let decodedLegacy = try JSONDecoder().decode(DouhuaBarSettings.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.enabledToppings == [.fileDropBowl])

        let converted = ScreenCoordinateSpace.quartzToAppKit(
            CGRect(x: 100, y: 0, width: 200, height: 38),
            primaryScreenHeight: 1169
        )
        #expect(converted == CGRect(x: 100, y: 1131, width: 200, height: 38))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("douhua-snap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = PersistenceStore(fileURL: tempDir.appendingPathComponent("config.v1.json"))
        let defaults = DouhuaBarSettings.defaultSettings()
        for _ in 0..<17 {
            _ = try store.saveRollingSnapshot(defaults)
        }
        let snaps = store.listSnapshots()
        #expect(snaps.count == 15)

        let micCtx = SystemContextSnapshot(isMicrophoneActive: true, isScreenSharingActive: true)
        #expect(TriggerEvaluator.matches(condition: .microphoneActive, context: micCtx))
        #expect(TriggerEvaluator.matches(condition: .screenSharingActive, context: micCtx))
    }

    @Test func volatileTelemetrySanitizerAndLegacyKeyMigration() {
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("下载 1.26 KB/s, 上传 0.74 KB/s") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("0KB/s\n11KB/s") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("2") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("99+") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("12:39") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("45%") == true)

        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("QQ") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("1Password") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("iStat Menus Status") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Gemini ステータス メニュー") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("LOGO 16 black") == false)

        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(
                forLegacyKey: "com.bjango.istatmenus.status::下载 1.47 MB/s, 上传 35.15 KB/s"
            ) == "com.bjango.istatmenus.status::iStat Menus Status"
        )
        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: "com.tencent.qq::2") == "com.tencent.qq::QQ"
        )
        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: "com.apple.MenuBarAgent::MenuBarAgent") == ""
        )
        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: "com.google.GeminiMacOS.launcher::Gemini ステータス メニュー") == nil
        )
        #expect(
            MenuBarTitleSanitizer.compactTelemetrySummary("0KB/s\n11KB/s") == "0KB/s · 11KB/s"
        )
    }

    @Test func visibleRightOfMainToggleNeverMisclassifiedAndTelemetryLoopPrevented() {
        // Simulates macOS 27 collapsed state where items to the right of mainToggle (x=1275) are visible onscreen
        // even if a stale profile savedPreference marked them as .hidden.
        let collapsedBoundaries = DividerBoundaries(
            hiddenDividerMaxX: 1275,
            hiddenDividerMinX: 1273,
            alwaysHiddenDividerMaxX: nil,
            alwaysHiddenDividerMinX: nil,
            mainToggleMinX: 1275
        )
        let onscreenRightItem = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 1314, y: 7, width: 63, height: 24),
            boundaries: collapsedBoundaries,
            savedPreference: .hidden
        )
        #expect(onscreenRightItem.section == .alwaysShown)
        #expect(onscreenRightItem.isOffscreen == false)

        // Under Native Hiding Mode (when divider geometry is disabled or suspended during capture),
        // saved rules must never be stomped to .alwaysShown just because the icon is temporarily onscreen.
        let preservedNativeHidden = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 1314, y: 7, width: 63, height: 24),
            boundaries: collapsedBoundaries,
            savedPreference: .hidden,
            ignoreDividerGeometryForSavedRules: true
        )
        #expect(preservedNativeHidden.section == .hidden)
        #expect(preservedNativeHidden.isOffscreen == false)

        // Default ShowForUpdates skips continuous network/sensor gauges to prevent show/hide loops,
        // while still watching normal messaging apps like QQ.
        let defaultWatch = ShowForUpdatesConfig(isEnabled: true, revealSeconds: 6.0, watchedCanonicalIDs: [])
        #expect(defaultWatch.watches(canonicalID: "com.bjango.istatmenus.status::iStat Menus Status") == false)
        #expect(defaultWatch.watches(canonicalID: "com.metacubex.ClashX.meta::ClashX Meta") == false)
        #expect(defaultWatch.watches(canonicalID: "com.tencent.qq::QQ") == true)

        let zh = L10n(language: .zhHans)
        let ja = L10n(language: .ja)
        #expect(zh.followAuthorGitHubTitle.contains("GitHub"))
        #expect(ja.followAuthorGitHubTitle.contains("GitHub"))
    }

    @Test func toppingSoundSettingsRoundTripAndLegacyDecoding() throws {
        var settings = DouhuaBarSettings.defaultSettings(language: .zhHans)
        #expect(settings.toppingSoundMode == .system)
        #expect(settings.toppingSystemSoundName == "Pop")
        #expect(settings.toppingCustomSoundPath.isEmpty)
        #expect(settings.startCollapsedOnLaunch == true)

        settings.toppingSoundMode = .customFile
        settings.toppingSystemSoundName = "Glass"
        settings.toppingCustomSoundPath = "/Users/example/ping.wav"
        settings.toppingSoundVolume = 0.65

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: data)
        #expect(decoded.toppingSoundMode == .customFile)
        #expect(decoded.toppingSystemSoundName == "Glass")
        #expect(decoded.toppingCustomSoundPath == "/Users/example/ping.wav")
        #expect(abs(decoded.toppingSoundVolume - 0.65) < 0.001)

        // Legacy minimal JSON missing new sound fields must decode cleanly with defaults.
        let minimalJSON = Data("{\"language\":\"en\"}".utf8)
        let legacyDecoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: minimalJSON)
        #expect(legacyDecoded.toppingSoundMode == .system)
        #expect(legacyDecoded.toppingSystemSoundName == "Pop")
        #expect(legacyDecoded.startCollapsedOnLaunch == true)
    }

    @Test func menuBarAgentPlistKeyParserAndOverflowMetadataDetection() {
        let p1 = MenuBarAgentPlistKeyParser.parse("status:com.tencent.qq::item-0")
        #expect(p1 == MenuBarAgentPlistKeyParser.ParsedKey(bundleIdentifier: "com.tencent.qq", itemToken: "item-0", isSystemModule: false))

        let p2 = MenuBarAgentPlistKeyParser.parse("module:BentoBox-0")
        #expect(p2 == MenuBarAgentPlistKeyParser.ParsedKey(bundleIdentifier: "com.apple.controlcenter", itemToken: "BentoBox-0", isSystemModule: true))

        #expect(MenuBarAgentPlistKeyParser.parse("widget-123") == nil)

        let p3 = MenuBarAgentPlistKeyParser.parse("com.foo.bar:Item-0")
        #expect(p3 == MenuBarAgentPlistKeyParser.ParsedKey(bundleIdentifier: "com.foo.bar", itemToken: "Item-0", isSystemModule: false))

        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "menu-bar-overflow-indicator", title: "", description: "") == true)
        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "AXOverflowButton", title: "", description: "") == true)
        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "", title: "Show hidden menu bar items", description: "") == true)
        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "", title: "<<", description: "") == true)
        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "", title: "«", description: "") == true)

        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "com.tencent.qq", title: "QQ", description: "") == false)
        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "", title: "WeChat", description: "微信") == false)
        #expect(MenuBarOverflowDetector.isOverflowIndicatorMetadata(identifier: "", title: "ClashX Meta", description: "") == false)

        #expect(MenuBarOverflowDetector.isExpandedOverflowIndicatorMetadata(identifier: "menu-bar-overflow-indicator-expanded", title: "", description: "") == true)
        #expect(MenuBarOverflowDetector.isExpandedOverflowIndicatorMetadata(identifier: "", title: ">>", description: "") == true)
        #expect(MenuBarOverflowDetector.isExpandedOverflowIndicatorMetadata(identifier: "", title: "Hide hidden menu bar items", description: "") == true)
        #expect(MenuBarOverflowDetector.isExpandedOverflowIndicatorMetadata(identifier: "menu-bar-overflow-indicator", title: "<<", description: "Show hidden menu bar items") == false)
    }

    @Test func identityReconcilerDeduplicatesSingleIconAndPreservesMultiSlot() {
        let excluded: Set<String> = ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.MenuBarAgent"]
        let result = MenuBarIdentityReconciler.reconcileSingleIconBundleDuplicates(
            liveKeysByBundle: [
                "org.p0deje.Maccy": ["org.p0deje.Maccy::Maccy"],
                "com.bjango.istatmenus.status": [
                    "com.bjango.istatmenus.status::CPU#slot0",
                    "com.bjango.istatmenus.status::Memory#slot1"
                ]
            ],
            cachedKeys: [
                "org.p0deje.Maccy::Maccy",
                "org.p0deje.Maccy::Maccy — 剪贴板历史记录",
                "com.bjango.istatmenus.status::Network#slot2"
            ],
            savedSections: [
                "org.p0deje.Maccy::Maccy — 剪贴板历史记录": .alwaysHidden,
                "com.bjango.istatmenus.status::Memory#slot1": .hidden
            ],
            excludedSystemBundles: excluded
        )

        #expect(result.staleCachedKeysToDrop == ["org.p0deje.Maccy::Maccy — 剪贴板历史记录"])
        #expect(result.migratedSectionsForLiveKeys == ["org.p0deje.Maccy::Maccy": .alwaysHidden])
        #expect(result.updatedSavedSections["org.p0deje.Maccy::Maccy"] == .alwaysHidden)
        #expect(result.updatedSavedSections["org.p0deje.Maccy::Maccy — 剪贴板历史记录"] == nil)
        #expect(result.updatedSavedSections["com.bjango.istatmenus.status::Memory#slot1"] == .hidden)
    }

    @Test func nativeHidingPlannerAllowlistAndSafetyRules() {
        let own = "com.douhuabar.app"
        let maccyHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "org.p0deje.Maccy", itemTitle: "Maccy"),
            displayName: "Maccy",
            ownerName: "Maccy",
            bundleIdentifier: "org.p0deje.Maccy",
            pid: 101,
            windowID: 11,
            bounds: CodableRect(x: 800, y: 0, width: 24, height: 24),
            section: .hidden
        )
        let qqAlwaysHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.qq", itemTitle: "QQ"),
            displayName: "QQ",
            ownerName: "QQ",
            bundleIdentifier: "com.tencent.qq",
            pid: 102,
            windowID: 12,
            bounds: CodableRect(x: 700, y: 0, width: 24, height: 24),
            section: .alwaysHidden
        )
        let lemonShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.LemonMonitor", itemTitle: "Lemon"),
            displayName: "Lemon",
            ownerName: "Lemon",
            bundleIdentifier: "com.tencent.LemonMonitor",
            pid: 103,
            windowID: 13,
            bounds: CodableRect(x: 1100, y: 0, width: 48, height: 24),
            section: .alwaysShown
        )
        let multiSlotShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.bjango.istatmenus.status", itemTitle: "CPU", axIdentifier: "CPU#slot0"),
            displayName: "CPU",
            ownerName: "iStat",
            bundleIdentifier: "com.bjango.istatmenus.status",
            pid: 104,
            windowID: 14,
            bounds: CodableRect(x: 1150, y: 0, width: 40, height: 24),
            section: .alwaysShown
        )
        let multiSlotHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.bjango.istatmenus.status", itemTitle: "Fans", axIdentifier: "Fans#slot1"),
            displayName: "Fans",
            ownerName: "iStat",
            bundleIdentifier: "com.bjango.istatmenus.status",
            pid: 104,
            windowID: 15,
            bounds: CodableRect(x: 750, y: 0, width: 40, height: 24),
            section: .hidden
        )

        let running: Set<String> = [
            own,
            "org.p0deje.Maccy",
            "com.tencent.qq",
            "com.tencent.LemonMonitor",
            "com.bjango.istatmenus.status",
            "com.apple.controlcenter"
        ]
        let items = [maccyHidden, qqAlwaysHidden, lemonShown, multiSlotShown, multiSlotHidden]

        // 1. Collapsed: conceal both .hidden (Maccy) and .alwaysHidden (QQ), but keep multi-slot & protected bundles allowed.
        let collapsedPlan = NativeHidingPlanner.computePlan(
            ownBundleID: own,
            runningBundleIDs: running,
            items: items,
            savedSections: ["com.tencent.qq::QQ": .alwaysHidden, "com.apple.controlcenter::Clock": .hidden],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: []
        )
        #expect(collapsedPlan.shouldRestrict == true)
        #expect(collapsedPlan.concealedBundleIDs == ["org.p0deje.Maccy", "com.tencent.qq"])
        #expect(collapsedPlan.allowedBundleIDs.contains(own))
        #expect(collapsedPlan.allowedBundleIDs.contains("com.bjango.istatmenus.status"))
        #expect(collapsedPlan.allowedBundleIDs.contains("com.tencent.LemonMonitor"))
        #expect(collapsedPlan.allowedBundleIDs.contains("com.apple.controlcenter"))
        #expect(!collapsedPlan.allowedBundleIDs.contains("org.p0deje.Maccy"))
        #expect(!collapsedPlan.allowedBundleIDs.contains("com.tencent.qq"))

        // 2. Temporary reveal of Maccy leaves only QQ concealed.
        let revealPlan = NativeHidingPlanner.computePlan(
            ownBundleID: own,
            runningBundleIDs: running,
            items: items,
            savedSections: [:],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: ["org.p0deje.Maccy"]
        )
        #expect(revealPlan.shouldRestrict == true)
        #expect(revealPlan.concealedBundleIDs == ["com.tencent.qq"])
        #expect(revealPlan.allowedBundleIDs.contains("org.p0deje.Maccy"))

        // 3. Expanded inline: conceal only .alwaysHidden (QQ), allow .hidden (Maccy).
        let inlinePlan = NativeHidingPlanner.computePlan(
            ownBundleID: own,
            runningBundleIDs: running,
            items: items,
            savedSections: [:],
            concealHidden: false,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: []
        )
        #expect(inlinePlan.shouldRestrict == true)
        #expect(inlinePlan.concealedBundleIDs == ["com.tencent.qq"])
        #expect(inlinePlan.allowedBundleIDs.contains("org.p0deje.Maccy"))

        // 4. All expanded: zero restrictions.
        let showAllPlan = NativeHidingPlanner.computePlan(
            ownBundleID: own,
            runningBundleIDs: running,
            items: items,
            savedSections: [:],
            concealHidden: false,
            concealAlwaysHidden: false,
            temporaryRevealBundleIDs: []
        )
        #expect(showAllPlan.shouldRestrict == false)
        #expect(showAllPlan.concealedBundleIDs.isEmpty)
    }

    @Test func nativeHidingSettingRoundTripAndLegacyDefault() throws {
        let minimalJSON = Data("{\"language\":\"zh-Hans\"}".utf8)
        let legacyDecoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: minimalJSON)
        #expect(legacyDecoded.useNativeMacOS27Hiding == true)
        #expect(legacyDecoded.hasMigratedToNativeMacOS27Default == false)

        let explicitLegacyFalseJSON = Data("{\"language\":\"zh-Hans\",\"useNativeMacOS27Hiding\":false}".utf8)
        let explicitFalseDecoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: explicitLegacyFalseJSON)
        #expect(explicitFalseDecoded.useNativeMacOS27Hiding == false)
        #expect(explicitFalseDecoded.hasMigratedToNativeMacOS27Default == false)

        var updated = explicitFalseDecoded
        updated.useNativeMacOS27Hiding = true
        updated.hasMigratedToNativeMacOS27Default = true
        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(DouhuaBarSettings.self, from: encoded)
        #expect(roundTripped.useNativeMacOS27Hiding == true)
        #expect(roundTripped.hasMigratedToNativeMacOS27Default == true)
    }

    @Test func nativeHidingExtraAllowedAndExtraConcealedAndAutomaticOverflow() {
        let own = "com.douhuabar.app"
        let lemonShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.LemonMonitor", itemTitle: "Lemon", axIdentifier: "Lemon"),
            displayName: "Lemon",
            ownerName: "Lemon",
            bundleIdentifier: "com.tencent.LemonMonitor",
            pid: 103,
            windowID: 13,
            bounds: CodableRect(x: 920, y: 0, width: 64, height: 24),
            section: .alwaysShown
        )
        let defenderShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.microsoft.wdav.tray", itemTitle: "Defender", axIdentifier: "Defender"),
            displayName: "Defender",
            ownerName: "Defender",
            bundleIdentifier: "com.microsoft.wdav.tray",
            pid: 104,
            windowID: 14,
            bounds: CodableRect(x: 990, y: 0, width: 40, height: 24),
            section: .alwaysShown
        )
        let clashHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.metacubex.ClashX.meta", itemTitle: "ClashX", axIdentifier: "ClashX"),
            displayName: "ClashX",
            ownerName: "ClashX",
            bundleIdentifier: "com.metacubex.ClashX.meta",
            pid: 105,
            windowID: 15,
            bounds: CodableRect(x: 860, y: 0, width: 52, height: 24),
            section: .hidden
        )
        let newAppShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.example.NewApp", itemTitle: "NewApp", axIdentifier: "NewApp"),
            displayName: "NewApp",
            ownerName: "NewApp",
            bundleIdentifier: "com.example.NewApp",
            pid: 106,
            windowID: 16,
            bounds: CodableRect(x: 1040, y: 0, width: 36, height: 24),
            section: .alwaysShown
        )
        let clockSystem = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.apple.controlcenter", itemTitle: "Clock", axIdentifier: "ControlCenter.Clock"),
            displayName: "Clock",
            ownerName: "ControlCenter",
            bundleIdentifier: "com.apple.controlcenter",
            pid: 107,
            windowID: 17,
            bounds: CodableRect(x: 1200, y: 0, width: 120, height: 24),
            section: .alwaysShown,
            isSystemItem: true
        )

        // 1. Severely crowded bar (leftmost x=860 vs leftBarrierX=900 -> remaining=-40pt):
        // should conceal .hidden (ClashX, +62pt -> 22pt < 28pt target) then cascade to .alwaysShown (Lemon),
        // never touching protected NewApp or Clock.
        let overflowed = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [clashHidden, lemonShown, defenderShown, newAppShown, clockSystem],
            allItems: [clashHidden, lemonShown, defenderShown, newAppShown, clockSystem],
            sawSystemOverflowIndicator: true,
            leftBarrierX: 900.0,
            screenMaxX: 1800.0,
            existingOverflowBundles: [],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(["com.example.NewApp", own])
        )
        #expect(overflowed.contains("com.metacubex.ClashX.meta"))
        #expect(overflowed.contains("com.tencent.LemonMonitor"))
        #expect(!overflowed.contains("com.example.NewApp"))
        #expect(!overflowed.contains("com.apple.controlcenter"))

        // 2. Proactive room-making only when remaining space is genuinely tight (< 12 + incoming):
        // With leftBarrierX=880 and lemon at x=920 (remaining=40pt), +36pt incoming needs 48pt -> conceals Lemon.
        let proactiveOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [lemonShown, defenderShown, clockSystem],
            allItems: [lemonShown, defenderShown, clockSystem],
            sawSystemOverflowIndicator: false,
            leftBarrierX: 880.0,
            screenMaxX: 1800.0,
            existingOverflowBundles: [],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(["org.p0deje.Maccy", own]),
            expectedIncomingItemWidth: 36.0
        )
        #expect(proactiveOverflow.contains("com.tencent.LemonMonitor"))
        #expect(!proactiveOverflow.contains("org.p0deje.Maccy"))

        // 2b. Non-crowded bar (e.g. 47pt left of Live Activity pill, no system overflow) must NOT falsely hide alwaysShown apps:
        let nonCrowdedOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [lemonShown, defenderShown, clockSystem],
            allItems: [lemonShown, defenderShown, clockSystem],
            sawSystemOverflowIndicator: false,
            leftBarrierX: 873.0, // 920 - 873 = 47pt remaining (>= 12pt)
            screenMaxX: 1800.0,
            existingOverflowBundles: [],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union([own]),
            expectedIncomingItemWidth: 0
        )
        #expect(nonCrowdedOverflow.isEmpty)

        // 3. Anti-flap hysteresis without deadlock: once Lemon (64pt + 10pt = 74pt span) is concealed,
        // if remaining=990-900=90pt -> restoring leaves 16pt (< 24pt restoreMinHeadroom), so it stays concealed;
        // once restoring leaves >= 24pt (leftBarrierX=885 -> 105-74=31pt >= 24pt), it automatically restores!
        let heldOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [defenderShown, clockSystem],
            allItems: [lemonShown, defenderShown, clockSystem],
            sawSystemOverflowIndicator: false,
            leftBarrierX: 900.0,
            screenMaxX: 1800.0,
            existingOverflowBundles: ["com.tencent.LemonMonitor"],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union([own]),
            expectedIncomingItemWidth: 0
        )
        #expect(heldOverflow.contains("com.tencent.LemonMonitor"))

        let releasedOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [defenderShown, clockSystem],
            allItems: [lemonShown, defenderShown, clockSystem],
            sawSystemOverflowIndicator: false,
            leftBarrierX: 885.0,
            screenMaxX: 1800.0,
            existingOverflowBundles: ["com.tencent.LemonMonitor"],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union([own]),
            expectedIncomingItemWidth: 0
        )
        #expect(releasedOverflow.isEmpty)

        // 4. NativeHidingPlanner honors extraAllowedBundleIDs (even if not yet in runningBundleIDs) & extraConcealedBundleIDs (even in inline mode):
        let plan = NativeHidingPlanner.computePlan(
            ownBundleID: own,
            runningBundleIDs: [own, "com.tencent.LemonMonitor", "com.microsoft.wdav.tray", "com.apple.controlcenter"],
            items: [lemonShown, defenderShown, clockSystem],
            savedSections: [:],
            concealHidden: false,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: [],
            extraAllowedBundleIDs: ["org.p0deje.Maccy"],
            extraConcealedBundleIDs: ["com.tencent.LemonMonitor", "com.apple.controlcenter"]
        )
        #expect(plan.shouldRestrict == true)
        #expect(plan.concealedBundleIDs == ["com.tencent.LemonMonitor"])
        #expect(plan.allowedBundleIDs.contains("org.p0deje.Maccy"))
        #expect(plan.allowedBundleIDs.contains("com.apple.controlcenter"))
        #expect(!plan.allowedBundleIDs.contains("com.tencent.LemonMonitor"))

        // 5. preferConcealingShownBeforeHidden yields .alwaysShown before .hidden during inline expand:
        let inlineYield = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [clashHidden, lemonShown, defenderShown, clockSystem],
            allItems: [clashHidden, lemonShown, defenderShown, clockSystem],
            sawSystemOverflowIndicator: true,
            leftBarrierX: 850.0,
            screenMaxX: 1800.0,
            existingOverflowBundles: [],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union([own]),
            preferConcealingShownBeforeHidden: true
        )
        #expect(inlineYield.contains("com.tencent.LemonMonitor"))
        #expect(!inlineYield.contains("com.metacubex.ClashX.meta"))
    }

    @Test func clippedEdgeSliverValidationAndNewItemDefaultSettings() throws {
        // Rejects asymmetric white half-pill clipped at left edge (e.g. notch overlap on Macs Fan Control 48x48):
        #expect(
            GlyphArtifactValidator.isClippedEdgeSliver(
                foregroundMinX: 0,
                foregroundMaxX: 9,
                foregroundCount: 400,
                foregroundMinY: 2,
                foregroundMaxY: 45,
                width: 48,
                height: 48
            ) == true
        )

        // Rejects asymmetric solid sliver clipped at right edge:
        #expect(
            GlyphArtifactValidator.isClippedEdgeSliver(
                foregroundMinX: 38,
                foregroundMaxX: 47,
                foregroundCount: 380,
                foregroundMinY: 4,
                foregroundMaxY: 43,
                width: 48,
                height: 48
            ) == true
        )

        // Accepts centered icons (QQ / LINE / Macs Fan Control normal fan):
        #expect(
            GlyphArtifactValidator.isClippedEdgeSliver(
                foregroundMinX: 8,
                foregroundMaxX: 40,
                foregroundCount: 520,
                foregroundMinY: 6,
                foregroundMaxY: 41,
                width: 48,
                height: 48
            ) == false
        )

        // Accepts full-width telemetry text (0KB/s 11KB/s):
        #expect(
            GlyphArtifactValidator.isClippedEdgeSliver(
                foregroundMinX: 1,
                foregroundMaxX: 94,
                foregroundCount: 1100,
                foregroundMinY: 6,
                foregroundMaxY: 40,
                width: 96,
                height: 48
            ) == false
        )

        // Legacy JSON defaults + round-trip for newItemsDefaultSection and hideShownItemsWhenRevealingHidden:
        let legacyJSON = Data("{\"language\":\"zh-Hans\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(DouhuaBarSettings.self, from: legacyJSON)
        #expect(decodedLegacy.newItemsDefaultSection == .alwaysShown)
        #expect(decodedLegacy.hideShownItemsWhenRevealingHidden == true)

        var custom = decodedLegacy
        custom.newItemsDefaultSection = .hidden
        custom.hideShownItemsWhenRevealingHidden = false
        let encoded = try JSONEncoder().encode(custom)
        let roundTripped = try JSONDecoder().decode(DouhuaBarSettings.self, from: encoded)
        #expect(roundTripped.newItemsDefaultSection == .hidden)
        #expect(roundTripped.hideShownItemsWhenRevealingHidden == false)
    }

    @Test func activationYieldRespectsFreeSpaceAndBundleIdentityMatcher() {
        let own = "com.douhuabar.app"
        let targetHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.google.GeminiMacOS.launcher", itemTitle: "Gemini", axIdentifier: "Gemini"),
            displayName: "Gemini",
            ownerName: "Gemini",
            bundleIdentifier: "com.google.GeminiMacOS.launcher",
            pid: 201,
            windowID: 21,
            bounds: CodableRect(x: 0, y: 0, width: 30, height: 24),
            section: .hidden,
            isOffscreen: true
        )

        let clashShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.metacubex.ClashX.meta", itemTitle: "ClashX Meta", axIdentifier: "ClashX"),
            displayName: "ClashX Meta",
            ownerName: "ClashX Meta",
            bundleIdentifier: "com.metacubex.ClashX.meta",
            pid: 202,
            windowID: 22,
            bounds: CodableRect(x: 1100, y: 0, width: 58, height: 24),
            section: .alwaysShown
        )
        let iStatShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.bjango.istatmenus.status", itemTitle: "iStat Menus", axIdentifier: "iStat"),
            displayName: "iStat Menus",
            ownerName: "iStat Menus Status",
            bundleIdentifier: "com.bjango.istatmenus.status",
            pid: 203,
            windowID: 23,
            bounds: CodableRect(x: 1168, y: 0, width: 70, height: 24),
            section: .alwaysShown
        )
        let defenderShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.microsoft.wdav.tray", itemTitle: "Microsoft Defender", axIdentifier: "Defender"),
            displayName: "Microsoft Defender",
            ownerName: "Microsoft Defender Helper",
            bundleIdentifier: "com.microsoft.wdav.tray",
            pid: 204,
            windowID: 24,
            bounds: CodableRect(x: 1248, y: 0, width: 32, height: 24),
            section: .alwaysShown
        )
        let lemonShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.LemonMonitor", itemTitle: "LemonMonitor", axIdentifier: "Lemon"),
            displayName: "LemonMonitor",
            ownerName: "LemonMonitor",
            bundleIdentifier: "com.tencent.LemonMonitor",
            pid: 205,
            windowID: 25,
            bounds: CodableRect(x: 1290, y: 0, width: 28, height: 24),
            section: .alwaysShown
        )
        let protectedOwnLeftmost = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: own, itemTitle: "Douhua Bar", axIdentifier: "DouhuaBar"),
            displayName: "Douhua Bar",
            ownerName: "Douhua Bar",
            bundleIdentifier: own,
            pid: 206,
            windowID: 26,
            bounds: CodableRect(x: 745, y: 0, width: 24, height: 24),
            section: .alwaysShown
        )

        // 1. Generous free space (leftmost = 1100, leftBarrier = 740 -> 360pt free): NEVER yield any shown app!
        let spaciousYield = NativeOverflowPlanner.computeActivationYieldBundles(
            visibleItems: [clashShown, iStatShown, defenderShown, lemonShown],
            targetItem: targetHidden,
            sawSystemOverflowIndicator: false,
            leftBarrierX: 740.0,
            screenMaxX: 1800.0,
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs,
            ownBundleID: own
        )
        #expect(spaciousYield.isEmpty)

        // 2. Tight free space (leftBarrier = 740, leftmost = 760 -> only 20pt free < 56pt needed): yield ONLY 1 leftmost item!
        let tightLeftmost = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.metacubex.ClashX.meta", itemTitle: "ClashX Meta", axIdentifier: "ClashX"),
            displayName: "ClashX Meta",
            ownerName: "ClashX Meta",
            bundleIdentifier: "com.metacubex.ClashX.meta",
            pid: 202,
            windowID: 22,
            bounds: CodableRect(x: 760, y: 0, width: 36, height: 24),
            section: .alwaysShown
        )
        let tightYield = NativeOverflowPlanner.computeActivationYieldBundles(
            visibleItems: [tightLeftmost, iStatShown, defenderShown, lemonShown],
            targetItem: targetHidden,
            sawSystemOverflowIndicator: false,
            leftBarrierX: 740.0,
            screenMaxX: 1800.0,
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs,
            ownBundleID: own
        )
        #expect(tightYield == ["com.metacubex.ClashX.meta"])

        // 3. Active system overflow indicator yields leftmost eligible third-party bundle while skipping own/protected bundles:
        let overflowYield = NativeOverflowPlanner.computeActivationYieldBundles(
            visibleItems: [protectedOwnLeftmost, tightLeftmost, iStatShown],
            targetItem: targetHidden,
            sawSystemOverflowIndicator: true,
            leftBarrierX: 730.0,
            screenMaxX: 1800.0,
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs,
            ownBundleID: own
        )
        #expect(overflowYield == ["com.metacubex.ClashX.meta"])
        #expect(!overflowYield.contains(own))

        // 4. BundleIdentityMatcher parent/child companion detection:
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.google.GeminiMacOS.launcher") == "com.google.GeminiMacOS")
        #expect(BundleIdentityMatcher.areRelated("com.google.GeminiMacOS.launcher", "com.google.GeminiMacOS") == true)
        #expect(BundleIdentityMatcher.areRelated("com.electron.lark.helper", "com.electron.lark") == true)
        #expect(BundleIdentityMatcher.areRelated("com.bjango.istatmenus.status", "com.bjango.istatmenus") == true)
        #expect(BundleIdentityMatcher.areRelated("com.microsoft.wdav.tray", "com.microsoft.wdav") == true)
        #expect(BundleIdentityMatcher.areRelated("com.apple.Safari", "com.apple.finder") == false)
    }

    @Test func unsavedNativeClassificationAndBackgroundDaemonAllowlist() {
        let boundaries = DividerBoundaries(
            hiddenDividerMaxX: 1200,
            hiddenDividerMinX: 1190,
            alwaysHiddenDividerMaxX: nil,
            alwaysHiddenDividerMinX: nil,
            mainToggleMinX: 1200
        )

        // 1. Unsaved newly launched app under Native Mode honors defaultSectionForUnsaved even if left of mainToggle or offscreen:
        let offscreenUnsavedDefaultShown = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: -100, y: 0, width: 24, height: 24),
            boundaries: boundaries,
            savedPreference: nil,
            ignoreDividerGeometryForSavedRules: true,
            defaultSectionForUnsaved: .alwaysShown
        )
        #expect(offscreenUnsavedDefaultShown.section == .alwaysShown)
        #expect(offscreenUnsavedDefaultShown.isOffscreen == true)

        let leftOfToggleUnsavedDefaultShown = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 950, y: 0, width: 28, height: 24),
            boundaries: boundaries,
            savedPreference: nil,
            ignoreDividerGeometryForSavedRules: true,
            defaultSectionForUnsaved: .alwaysShown
        )
        #expect(leftOfToggleUnsavedDefaultShown.section == .alwaysShown)
        #expect(leftOfToggleUnsavedDefaultShown.isOffscreen == false)

        let unsavedDefaultHidden = LayoutClassifier.classifySection(
            itemBounds: CodableRect(x: 1320, y: 0, width: 28, height: 24),
            boundaries: boundaries,
            savedPreference: nil,
            ignoreDividerGeometryForSavedRules: true,
            defaultSectionForUnsaved: .hidden
        )
        #expect(unsavedDefaultHidden.section == .hidden)

        // 2. NativeHidingPlanner keeps LSBackgroundOnly / LaunchAgent items (present in scanned `items`
        // but missing from `runningBundleIDs`) in `allowedBundleIDs` unless explicitly concealed:
        let bgShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "at.obdev.littlesnitch.agent", itemTitle: "Little Snitch", axIdentifier: "LS"),
            displayName: "Little Snitch",
            ownerName: "Little Snitch Agent",
            bundleIdentifier: "at.obdev.littlesnitch.agent",
            pid: 501,
            windowID: 51,
            bounds: CodableRect(x: 1120, y: 0, width: 28, height: 24),
            section: .alwaysShown
        )
        let concealedApp = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.crystalidea.macsfancontrol", itemTitle: "Macs Fan Control", axIdentifier: "MFC"),
            displayName: "Macs Fan Control",
            ownerName: "Macs Fan Control",
            bundleIdentifier: "com.crystalidea.macsfancontrol",
            pid: 502,
            windowID: 52,
            bounds: CodableRect(x: -100, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let plan = NativeHidingPlanner.computePlan(
            ownBundleID: "com.douhuabar.app",
            runningBundleIDs: ["com.crystalidea.macsfancontrol"],
            items: [bgShown, concealedApp],
            savedSections: ["com.crystalidea.macsfancontrol::Macs Fan Control": .hidden],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: []
        )
        #expect(plan.shouldRestrict == true)
        #expect(plan.allowedBundleIDs.contains("at.obdev.littlesnitch.agent"))
        #expect(plan.concealedBundleIDs.contains("com.crystalidea.macsfancontrol"))
        #expect(!plan.allowedBundleIDs.contains("com.crystalidea.macsfancontrol"))
    }

    @Test func appCompatibilityRegistryAndSpecialIdentityHandling() {
        // 1. Assertion-suspension compatibility apps (Qt / Setapp / custom status items)
        #expect(AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: "com.crystalidea.macsfancontrol") == true)
        #expect(AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: "com.setapp.DesktopClient") == true)
        #expect(AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: "com.tencent.qq") == false)

        // 2. Multi-slot iStat Menus variants + Little Snitch anti-yield rules
        let iStatVariants = [
            "com.bjango.istatmenus",
            "com.bjango.istatmenus.status",
            "com.bjango.istatmenusstatus",
            "com.bjango.istatmenus-setapp.status",
            "Y93TK974AT.com.bjango.istatmenus.status.mas",
            "com.bjango.istatmenus.cpu"
        ]
        for bid in iStatVariants {
            #expect(AppCompatibilityRegistry.isMultiSlotStatusApp(bundleID: bid) == true)
            #expect(AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: bid) == true)
            #expect(AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: bid) == true)
        }
        #expect(AppCompatibilityRegistry.shouldAvoidAutoYieldInOverflow(bundleID: "at.obdev.littlesnitch.agent") == true)

        // 3. Physical HID click preference & extended cursor hold (Bartender 7 click rules + Qt/Electron)
        for bid in [
            "com.1password.1password",
            "com.1password.1password.helper",
            "com.bitwarden.desktop",
            "com.figma.Desktop",
            "com.manytricks.witchdaemon",
            "com.crystalidea.macsfancontrol"
        ] {
            #expect(AppCompatibilityRegistry.prefersPhysicalHIDClick(bundleID: bid) == true)
            #expect(AppCompatibilityRegistry.skipPIDClickFallback(bundleID: bid) == true)
            #expect(AppCompatibilityRegistry.cursorHoldAfterClickUpMs(bundleID: bid) == 90)
        }
        #expect(AppCompatibilityRegistry.cursorHoldAfterClickUpMs(bundleID: "com.electron.lark.helper") == 90)
        #expect(AppCompatibilityRegistry.cursorHoldAfterClickUpMs(bundleID: "com.tencent.WeWorkMac") == 55)

        // 4. Special-identity apps and short menu bar width hints
        #expect(AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: "com.google.GoogleDrive") == true)
        #expect(AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: "com.privateinternetaccess.osx.PIA-VPN") == true)
        #expect(AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: "com.backblaze.bzbmenu") == true)
        #expect(AppCompatibilityRegistry.usesShortAppMenuBarWidthHint(bundleID: "io.alacritty") == true)
        #expect(AppCompatibilityRegistry.usesShortAppMenuBarWidthHint(bundleID: "com.busymac.busycal3") == true)
        #expect(AppCompatibilityRegistry.usesShortAppMenuBarWidthHint(bundleID: "com.apple.Finder") == false)

        // 5. Protected system bundles include Bartender 7 Apple menu bar extras
        for sysBid in [
            "com.apple.screencaptureui",
            "com.apple.SSMenuAgent",
            "com.apple.LocationMenu",
            "com.apple.Passwords.MenuBarExtra",
            "com.apple.weather.menu"
        ] {
            #expect(NativeHidingPlanner.protectedBundleIDs.contains(sysBid) == true)
        }

        // 6. NativeOverflowPlanner yields normal third-party apps before iStat / Little Snitch
        let iStatLeft = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.bjango.istatmenus.status", itemTitle: "iStat Menus", axIdentifier: "iStat"),
            displayName: "iStat Menus",
            ownerName: "iStat Menus Status",
            bundleIdentifier: "com.bjango.istatmenus.status",
            pid: 301,
            windowID: 31,
            bounds: CodableRect(x: 750, y: 0, width: 80, height: 24),
            section: .alwaysShown
        )
        let normalRight = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.metacubex.ClashX.meta", itemTitle: "ClashX Meta", axIdentifier: "ClashX"),
            displayName: "ClashX Meta",
            ownerName: "ClashX Meta",
            bundleIdentifier: "com.metacubex.ClashX.meta",
            pid: 302,
            windowID: 32,
            bounds: CodableRect(x: 840, y: 0, width: 60, height: 24),
            section: .alwaysShown
        )
        let targetHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.crystalidea.macsfancontrol", itemTitle: "Macs Fan Control", axIdentifier: "MFC"),
            displayName: "Macs Fan Control",
            ownerName: "Macs Fan Control",
            bundleIdentifier: "com.crystalidea.macsfancontrol",
            pid: 303,
            windowID: 33,
            bounds: CodableRect(x: -100, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let yieldSet = NativeOverflowPlanner.computeActivationYieldBundles(
            visibleItems: [iStatLeft, normalRight],
            targetItem: targetHidden,
            sawSystemOverflowIndicator: true,
            leftBarrierX: 740.0,
            screenMaxX: 1800.0,
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs,
            ownBundleID: "com.douhuabar.app"
        )
        #expect(yieldSet == ["com.metacubex.ClashX.meta"])

        // 7. Reconciler skips aggressive deduplication for special-identity apps (e.g. Google Drive)
        let reconcile = MenuBarIdentityReconciler.reconcileSingleIconBundleDuplicates(
            liveKeysByBundle: ["com.google.GoogleDrive": ["com.google.GoogleDrive::DriveMain"]],
            cachedKeys: ["com.google.GoogleDrive::DriveMain", "com.google.GoogleDrive::DriveSecondary"],
            savedSections: [:],
            excludedSystemBundles: ["com.apple.controlcenter"]
        )
        #expect(reconcile.staleCachedKeysToDrop.isEmpty)
    }

    @Test func neighborContaminatedEdgeCropAndCaptureSafety() {
        // 1. Rejects synthetic `[WeChat cut at x=0] + 6px gap + [Maccy]` (56x44)
        var wechatMaccyCols = [Int](repeating: 0, count: 56)
        for x in 0..<14 { wechatMaccyCols[x] = 16 }
        // gap at 14..<20 (6 empty columns)
        for x in 20..<44 { wechatMaccyCols[x] = 18 }
        #expect(
            GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
                width: 56,
                height: 44,
                columnForegroundCounts: wechatMaccyCols,
                leftEdgeForegroundCount: 14,
                rightEdgeForegroundCount: 0
            ) == true
        )

        // 2. Rejects synthetic `[sliver at x=0] + 5px gap + [QQ] + [cut at x=w-1]` (52x44)
        var sliverQQCols = [Int](repeating: 0, count: 52)
        for x in 0..<4 { sliverQQCols[x] = 10 }
        // gap at 4..<9 (5 empty columns)
        for x in 9..<36 { sliverQQCols[x] = 20 }
        // gap at 36..<48
        for x in 48..<52 { sliverQQCols[x] = 10 }
        #expect(
            GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
                width: 52,
                height: 44,
                columnForegroundCounts: sliverQQCols,
                leftEdgeForegroundCount: 10,
                rightEdgeForegroundCount: 10
            ) == true
        )

        // 3. Rejects severe single-edge cut (`leftEdgeForegroundCount = 20` on `48x44`)
        var severeSingleCols = [Int](repeating: 0, count: 48)
        for x in 0..<18 { severeSingleCols[x] = 20 }
        #expect(
            GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
                width: 48,
                height: 44,
                columnForegroundCounts: severeSingleCols,
                leftEdgeForegroundCount: 20,
                rightEdgeForegroundCount: 0
            ) == true
        )

        // 4. Accepts centered clean single icon (56x44, margins at 0..8 and 48..55)
        var cleanSingleCols = [Int](repeating: 0, count: 56)
        for x in 9..<47 { cleanSingleCols[x] = 22 }
        #expect(
            GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
                width: 56,
                height: 44,
                columnForegroundCounts: cleanSingleCols,
                leftEdgeForegroundCount: 0,
                rightEdgeForegroundCount: 0
            ) == false
        )

        // 5. Accepts centered two-part icon with clean transparent borders
        var cleanTwoPartCols = [Int](repeating: 0, count: 56)
        for x in 10..<22 { cleanTwoPartCols[x] = 18 }
        for x in 30..<44 { cleanTwoPartCols[x] = 18 }
        #expect(
            GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
                width: 56,
                height: 44,
                columnForegroundCounts: cleanTwoPartCols,
                leftEdgeForegroundCount: 0,
                rightEdgeForegroundCount: 0
            ) == false
        )

        // 6. Accepts wide telemetry icon (166x44)
        var wideTelemetryCols = [Int](repeating: 0, count: 166)
        for x in 0..<70 { wideTelemetryCols[x] = 20 }
        for x in 80..<166 { wideTelemetryCols[x] = 20 }
        #expect(
            GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
                width: 166,
                height: 44,
                columnForegroundCounts: wideTelemetryCols,
                leftEdgeForegroundCount: 20,
                rightEdgeForegroundCount: 20
            ) == false
        )

        // 7. Verifies all 5 branches of MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: false,
                isOverflowExpanded: true,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: true
            ) == .blockAll
        )
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: true,
                isOverflowExpanded: false,
                isAllExpandedForOrganizing: true,
                allowUncachedDuringOverflow: true
            ) == .blockAll
        )
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: true,
                isOverflowExpanded: false,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: false
            ) == .blockAll
        )
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: true,
                isOverflowExpanded: false,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: true
            ) == .allowUncachedRightOfOverflowOnly
        )
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: false,
                isOverflowExpanded: false,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: false
            ) == .allowAll
        )
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: true,
                isOverflowExpanded: true,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: true,
                allowTargetedCompatDuringExpandedOverflow: true
            ) == .allowUncachedTargetedCompatOnly
        )
    }

    @Test func floatingBarLayoutMetricsAndFocusIconResolver() {
        let gHeight = FloatingBarLayoutMetrics.glyphHeight(iconSize: 30.0)
        #expect(gHeight == 24.0)

        // 6 hidden items matching real user sizes (WeChat 40x24, Maccy 34x24, QQ 46x24, WeWork 30x24, MacsFan 24x24, Gemini 34.5x24)
        let sizes: [(Double?, Double?)] = [
            (40.0, 24.0),
            (34.0, 24.0),
            (46.0, 24.0),
            (30.0, 24.0),
            (24.0, 24.0),
            (34.5, 24.0)
        ]
        let slotWidths = sizes.map {
            FloatingBarLayoutMetrics.slotWidth(snapshotWidth: $0.0, snapshotHeight: $0.1, glyphHeight: gHeight)
        }
        let panelW = FloatingBarLayoutMetrics.panelWidth(
            slotWidths: slotWidths,
            utilityButtonCount: 5,
            screenVisibleWidth: 1800.0
        )
        let sumSlotsAndGaps = slotWidths.reduce(0.0, +) + 5.0 * 3.0 + 6.0
        let expectedUtilityCluster = 5.0 * 24.0 + 4.0 * 5.0
        #expect(panelW >= sumSlotsAndGaps + expectedUtilityCluster + 50.0)

        // Focus mode icon fallback resolver across EN / ZH / JA
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Sleep", description: "Sleep Focus") == "bed.double.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "睡眠", description: "") == "bed.double.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "おやすみ", description: "") == "bed.double.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Work", description: "") == "person.crop.square.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "仕事", description: "工作") == "person.crop.square.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Driving Focus", description: "") == "car.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Gaming", description: "") == "gamecontroller.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Reading", description: "") == "book.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Personal", description: "") == "person.fill")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Fitness", description: "") == "figure.run")
        #expect(SystemFocusIconResolver.fallbackSymbolName(title: "Do Not Disturb", description: "勿扰模式") == "moon.fill")
    }

    @Test func hotkeyDisabledQuickHideModifiersAndConflictDetection() throws {
        // 1. Disabled vs enabled ShortcutKeyCombo (including keyCode 0 'A' with Cmd modifier)
        #expect(ShortcutKeyCombo.disabled.isDisabled)
        #expect(ShortcutKeyCombo.disabled.displayString == "—")
        let cmdA = ShortcutKeyCombo(keyCode: 0, carbonModifiers: 256)
        #expect(!cmdA.isDisabled)
        #expect(cmdA.displayString == "⌘ A")

        // 2. MenuBarQuickHideModifier exact matching
        #expect(MenuBarQuickHideModifier.optionRightClick.isEnabled)
        #expect(MenuBarQuickHideModifier.optionRightClick.matches(command: false, option: true, control: false, shift: false))
        #expect(!MenuBarQuickHideModifier.optionRightClick.matches(command: true, option: true, control: false, shift: false))

        #expect(MenuBarQuickHideModifier.controlRightClick.matches(command: false, option: false, control: true, shift: false))
        #expect(!MenuBarQuickHideModifier.controlRightClick.matches(command: false, option: true, control: true, shift: false))

        #expect(MenuBarQuickHideModifier.commandOptionRightClick.matches(command: true, option: true, control: false, shift: false))
        #expect(!MenuBarQuickHideModifier.commandOptionRightClick.matches(command: true, option: true, control: true, shift: false))

        #expect(MenuBarQuickHideModifier.shiftOptionRightClick.matches(command: false, option: true, control: false, shift: true))
        #expect(!MenuBarQuickHideModifier.shiftOptionRightClick.matches(command: false, option: true, control: false, shift: false))

        #expect(!MenuBarQuickHideModifier.disabled.isEnabled)
        #expect(!MenuBarQuickHideModifier.disabled.matches(command: false, option: true, control: false, shift: false))

        // 3. Conflict detection ignores .disabled duplicates, flags colliding enabled shortcuts
        let conflicts = HotkeyConflictDetector.conflictingIdentifiers(in: [
            ("commandBar", .defaultCommandBar),
            ("toggleHidden", .defaultToggleHidden),
            ("toggleFloatingBar", .defaultToggleHidden),
            ("toggleOrganize", .disabled),
            ("toggleFocusMode", .disabled)
        ])
        #expect(conflicts == Set(["toggleHidden", "toggleFloatingBar"]))

        // 4. Round-trip persistence of customized hotkeys & quick-hide gesture
        var custom = DouhuaBarSettings.defaultSettings(language: .zhHans)
        custom.toggleOrganizeHotkey = .disabled
        custom.toggleFocusModeHotkey = cmdA
        custom.menuBarQuickHideGesture = .commandOptionRightClick
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: encoded)
        #expect(decoded.toggleOrganizeHotkey == .disabled)
        #expect(decoded.toggleFocusModeHotkey == cmdA)
        #expect(decoded.menuBarQuickHideGesture == .commandOptionRightClick)
    }

    @Test func trackedApplicationsCodecAndHidingEnginePersistence() throws {
        // 1. Sample TrackedApplications payload mirroring macOS 27 group.com.apple.controlcenter.plist
        let initialEntries: [[String: Any]] = [
            // Normal third-party app (QQ), initially allowed
            [
                "location": ["bundle": ["_0": "com.tencent.qq"]],
                "isAllowed": true,
                "customMeta": "keep-me"
            ],
            // Multi-location launcher app (Gemini)
            [
                "location": ["bundle": ["_0": "com.google.GeminiMacOS"]],
                "menuItemLocations": [
                    ["bundle": ["_0": "com.google.GeminiMacOS.launcher"]]
                ],
                "isAllowed": true
            ],
            // Adhoc binary entry without bundle id
            [
                "location": ["adhocBinary": ["_0": ["relative": "file:///usr/local/bin/adhoc-tray"]]],
                "isAllowed": true
            ],
            // Unhidden app (ClashX Meta) that must remain untouched
            [
                "location": ["bundle": ["_0": "com.west2online.ClashX"]],
                "isAllowed": true
            ],
            // App already disabled by the user before Douhua Bar touched it
            [
                "location": ["bundle": ["_0": "org.example.AlreadyDisabled"]],
                "isAllowed": false
            ],
            // Protected Control Center entry must never be mutated
            [
                "location": ["bundle": ["_0": "com.apple.controlcenter"]],
                "isAllowed": true
            ]
        ]

        // Encode as binary plist Data just like macOS SecuredPreferencesController does
        let binaryBlob = try PropertyListSerialization.data(
            fromPropertyList: initialEntries,
            format: .binary,
            options: 0
        )

        // Hide QQ, Gemini launcher, adhoc-tray, AlreadyDisabled, ControlCenter (protected), and a missing bundle
        let mutated = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: binaryBlob,
                desiredHiddenBundles: [
                    "com.tencent.qq",
                    "com.google.GeminiMacOS.launcher",
                    "com.example.adhoc",
                    "org.example.AlreadyDisabled",
                    "com.apple.controlcenter",
                    "com.nonexistent.tray"
                ],
                protectedBundles: ["com.apple.controlcenter"],
                runningAppPathsByBundleLower: [
                    "com.example.adhoc": "/usr/local/bin/adhoc-tray"
                ],
                existingJournal: [:]
            )
        )

        // Must preserve binary Data format
        let updatedData = try #require(mutated.updatedValue as? Data)
        let decodedUpdated = try #require(
            TrackedApplicationsPlistCodec.decodeEntries(from: updatedData)?.entries
        )

        #expect(mutated.changedBundleIDs == Set(["com.tencent.qq", "com.google.geminimacos.launcher", "com.example.adhoc"]))
        #expect(mutated.matchedHiddenBundleIDs == Set(["com.tencent.qq", "com.google.geminimacos.launcher", "com.example.adhoc", "org.example.alreadydisabled"]))
        #expect(mutated.unmatchedHiddenBundleIDs == Set(["com.nonexistent.tray"]))

        // Option 2: AlreadyDisabled started as `isAllowed == false` (user disabled in System Settings),
        // so Douhua Bar must NOT claim ownership in the journal or turn it back on automatically.
        #expect(mutated.updatedJournal["com.tencent.qq"] == true)
        #expect(mutated.updatedJournal["org.example.alreadydisabled"] == nil)

        // Verify unhidden & protected entries were untouched, and custom keys survived
        #expect((decodedUpdated[0]["isAllowed"] as? Bool) == false)
        #expect((decodedUpdated[0]["customMeta"] as? String) == "keep-me")
        #expect((decodedUpdated[1]["isAllowed"] as? Bool) == false)
        #expect((decodedUpdated[2]["isAllowed"] as? Bool) == false)
        #expect((decodedUpdated[3]["isAllowed"] as? Bool) == true)
        #expect((decodedUpdated[4]["isAllowed"] as? Bool) == false)
        #expect((decodedUpdated[5]["isAllowed"] as? Bool) == true)

        // 2. Partial reveal (keep only QQ hidden) AND raw array format check
        let partial = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: decodedUpdated,
                desiredHiddenBundles: ["com.tencent.qq"],
                protectedBundles: ["com.apple.controlcenter"],
                runningAppPathsByBundleLower: [:],
                existingJournal: mutated.updatedJournal
            )
        )
        let decodedPartial = try #require(partial.updatedValue as? [[String: Any]])
        #expect((decodedPartial[0]["isAllowed"] as? Bool) == false) // still hidden
        #expect((decodedPartial[1]["isAllowed"] as? Bool) == true)  // Gemini restored
        #expect((decodedPartial[2]["isAllowed"] as? Bool) == true)  // adhoc-tray restored
        #expect((decodedPartial[4]["isAllowed"] as? Bool) == false) // AlreadyDisabled stays OFF (respects System Settings)
        #expect(partial.updatedJournal == ["com.tencent.qq": true])

        // 3. Full restore clears journal completely without forcing user-disabled entries on
        let restored = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: decodedPartial,
                desiredHiddenBundles: [],
                protectedBundles: ["com.apple.controlcenter"],
                runningAppPathsByBundleLower: [:],
                existingJournal: partial.updatedJournal
            )
        )
        let decodedRestored = try #require(restored.updatedValue as? [[String: Any]])
        #expect((decodedRestored[0]["isAllowed"] as? Bool) == true)
        #expect((decodedRestored[4]["isAllowed"] as? Bool) == false)
        #expect(restored.updatedJournal.isEmpty)

        // 3b. Manual "Reset Visibility" (`forceAllowBundles`) explicitly forces even unjournaled false entries to `true`
        let forcedReset = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: decodedRestored,
                desiredHiddenBundles: [],
                protectedBundles: ["com.apple.controlcenter"],
                runningAppPathsByBundleLower: [:],
                forceAllowBundles: ["org.example.AlreadyDisabled"],
                existingJournal: [:]
            )
        )
        let decodedForced = try #require(forcedReset.updatedValue as? [[String: Any]])
        #expect((decodedForced[4]["isAllowed"] as? Bool) == true)

        // 4. MacOS27HidingEngine persistence & legacy JSON backwards compatibility
        var ccSettings = DouhuaBarSettings.defaultSettings(language: .zhHans)
        ccSettings.hidingEngine = .controlCenterNative
        let ccData = try JSONEncoder().encode(ccSettings)
        let ccDecoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: ccData)
        #expect(ccDecoded.hidingEngine == .controlCenterNative)
        #expect(ccDecoded.useNativeMacOS27Hiding == true)

        let legacyClassicJSON = """
        {
          "activeProfileId": "11111111-1111-1111-1111-111111111111",
          "useNativeMacOS27Hiding": false,
          "profiles": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "LegacyClassic",
              "iconName": "macwindow",
              "itemSections": {},
              "autoCollapseEnabled": true,
              "autoCollapseDelay": 10.0,
              "preferFloatingBar": true
            }
          ]
        }
        """
        let legacyDecoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: Data(legacyClassicJSON.utf8))
        #expect(legacyDecoded.hidingEngine == .classicSpacer)
        #expect(legacyDecoded.useNativeMacOS27Hiding == false)
    }

    @Test func trackedApplicationsJSONEncodingAndModernKey() throws {
        // macOS 27.2 stores `trackedApplications` (lowercase) and may encode it as JSON Data.
        #expect(TrackedApplicationsPlistCodec.candidateKeys.first == "trackedApplications")
        let entries: [[String: Any]] = [
            ["location": ["bundle": ["_0": "com.tencent.qq"]], "isAllowed": true],
            ["location": ["bundle": ["_0": "com.west2online.ClashX"]], "isAllowed": true]
        ]
        let json = try JSONSerialization.data(withJSONObject: entries)
        let decoded = try #require(TrackedApplicationsPlistCodec.decodeEntriesWithEncoding(from: json))
        #expect(decoded.encoding == .jsonData)

        let mutated = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: json,
                desiredHiddenBundles: ["com.tencent.qq"],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                existingJournal: [:]
            )
        )
        let outData = try #require(mutated.updatedValue as? Data)
        let reparsed = try #require(try JSONSerialization.jsonObject(with: outData) as? [[String: Any]])
        #expect((reparsed[0]["isAllowed"] as? Bool) == false)
        #expect((reparsed[1]["isAllowed"] as? Bool) == true)

        // No-op mutation returns the original value untouched (no rewrite churn).
        let noop = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: outData,
                desiredHiddenBundles: ["com.tencent.qq"],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                existingJournal: mutated.updatedJournal
            )
        )
        #expect(noop.changedBundleIDs.isEmpty)
        #expect((noop.updatedValue as? Data) == outData)
    }

    @Test func menuBarWindowFilterStrictLayerAndFocusRules() {
        #expect(
            MenuBarWindowFilter.shouldAcceptWindow(
                layer: 25,
                ownerName: "Maccy",
                windowName: "Maccy",
                bundleID: "org.p0deje.Maccy",
                isInWindowServerMenuBarList: true
            ) == true
        )
        #expect(
            MenuBarWindowFilter.shouldAcceptWindow(
                layer: 101,
                ownerName: "Focus",
                windowName: "Sleep",
                bundleID: "com.apple.Focus",
                isInWindowServerMenuBarList: false
            ) == true
        )
        #expect(
            MenuBarWindowFilter.shouldAcceptWindow(
                layer: 101,
                ownerName: "Finder",
                windowName: "QuickLookPopup",
                bundleID: "com.apple.finder",
                isInWindowServerMenuBarList: false
            ) == false
        )
        #expect(
            MenuBarWindowFilter.shouldAcceptWindow(
                layer: 101,
                ownerName: "Control Center",
                windowName: "FocusModes",
                bundleID: "com.apple.controlcenter",
                isInWindowServerMenuBarList: false
            ) == true
        )
        #expect(
            MenuBarWindowFilter.shouldAcceptWindow(
                layer: 25,
                ownerName: "Control Center",
                windowName: "SystemStatusItemClone",
                bundleID: "com.apple.controlcenter",
                isInWindowServerMenuBarList: true
            ) == false
        )
        #expect(
            MenuBarWindowFilter.shouldAcceptWindow(
                layer: 24,
                ownerName: "Window Server",
                windowName: "Menubar",
                bundleID: "com.apple.windowserver",
                isInWindowServerMenuBarList: true
            ) == false
        )
    }

    @Test func runtimeGuardsWindowChangeGenerationAndCrowdingDebounce() {
        // 1. WindowIDChangeDetector skips identical ordered signatures and flags reordering/resize/invalidate
        var detector = WindowIDChangeDetector()
        let sigA = [
            MenuBarWindowEntrySignature(windowID: 10, roundedX: 1200, roundedWidth: 28),
            MenuBarWindowEntrySignature(windowID: 11, roundedX: 1160, roundedWidth: 32)
        ]
        #expect(detector.hasChanged(comparedTo: sigA) == true)
        detector.update(with: sigA)
        #expect(detector.hasChanged(comparedTo: sigA) == false)

        let sigReordered = [sigA[1], sigA[0]]
        #expect(detector.hasChanged(comparedTo: sigReordered) == true)

        detector.invalidate()
        #expect(detector.hasChanged(comparedTo: sigA) == true)

        // 2. GenerationGate rejects stale generations once advanced
        var gate = GenerationGate()
        let g1 = gate.advance()
        #expect(gate.canCommit(generation: g1) == true)
        let g2 = gate.advance()
        #expect(gate.canCommit(generation: g1) == false)
        #expect(gate.canCommit(generation: g2) == true)

        // 3. CrowdingDebouncer debounces transient spikes, respects cooldown, and suppresses Space transitions
        var debouncer = CrowdingDebouncer(debounceInterval: 0.35, mutationCooldown: 1.2, spaceTransitionCooldown: 0.8)
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

        // First sighting starts debounce timer -> nil
        #expect(debouncer.evaluate(proposedBundles: ["com.example.a"], currentBundles: [], now: t0) == nil)
        // Too early (0.2s < 0.35s) -> nil
        #expect(debouncer.evaluate(proposedBundles: ["com.example.a"], currentBundles: [], now: t0.addingTimeInterval(0.2)) == nil)
        // Past 0.35s -> commits
        let committed = debouncer.evaluate(proposedBundles: ["com.example.a"], currentBundles: [], now: t0.addingTimeInterval(0.4))
        #expect(committed == Set(["com.example.a"]))

        // During mutationCooldown (0.4 + 0.5 < 0.4 + 1.2) -> suppressed
        #expect(debouncer.evaluate(proposedBundles: ["com.example.a", "com.example.b"], currentBundles: ["com.example.a"], now: t0.addingTimeInterval(0.9)) == nil)

        // External Space transition suppresses updates (including empty clears) for 0.8s
        let tSpace = t0.addingTimeInterval(3.0)
        debouncer.recordExternalTransition(at: tSpace)
        #expect(debouncer.evaluate(proposedBundles: ["com.example.a", "com.example.b"], currentBundles: ["com.example.a"], now: tSpace.addingTimeInterval(0.3)) == nil)
        #expect(debouncer.evaluate(proposedBundles: [], currentBundles: ["com.example.a"], now: tSpace.addingTimeInterval(0.35)) == nil)

        // After Space transition cooldown + debounce window, clearing all overflow bundles commits cleanly
        #expect(debouncer.evaluate(proposedBundles: [], currentBundles: ["com.example.a"], now: tSpace.addingTimeInterval(0.9)) == nil)
        let cleared = debouncer.evaluate(proposedBundles: [], currentBundles: ["com.example.a"], now: tSpace.addingTimeInterval(1.3))
        #expect(cleared == Set<String>())
    }

    @Test func trackedApplicationsExecutablePathAndRelatedCompanionMatching() throws {
        // 1. Entries with `_0.relative`, direct string `executable`, parent bundle ID, and alwaysShown parent guard
        let entries: [[String: Any]] = [
            [
                "location": ["adhocBinary": ["_0": ["relative": "file:///Applications/Foo.app/Contents/MacOS/FooHelper"]]],
                "isAllowed": true
            ],
            [
                "location": ["executable": "/usr/local/bin/bare-agent"],
                "isAllowed": true
            ],
            [
                "location": ["bundle": ["_0": "com.google.GeminiMacOS"]],
                "isAllowed": true
            ],
            [
                "location": ["bundle": ["_0": "com.example.parent"]],
                "isAllowed": true
            ]
        ]

        let result = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: entries,
                desiredHiddenBundles: [
                    "com.example.foo",
                    "com.example.bare",
                    "com.google.GeminiMacOS.launcher",
                    "com.example.parent.helper"
                ],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [
                    "com.example.foo": "/Applications/Foo.app/Contents/MacOS/FooHelper",
                    "com.example.bare": "/usr/local/bin/bare-agent"
                ],
                alwaysShownBundles: ["com.example.parent"],
                existingJournal: [:]
            )
        )

        let decoded = try #require(result.updatedValue as? [[String: Any]])
        #expect((decoded[0]["isAllowed"] as? Bool) == false)
        #expect((decoded[1]["isAllowed"] as? Bool) == false)
        #expect((decoded[2]["isAllowed"] as? Bool) == false)
        // Parent explicitly marked alwaysShown must remain allowed (not hidden by companion request).
        #expect((decoded[3]["isAllowed"] as? Bool) == true)

        #expect(result.matchedHiddenBundleIDs == Set([
            "com.example.foo",
            "com.example.bare",
            "com.google.geminimacos.launcher"
        ]))
        #expect(result.unmatchedHiddenBundleIDs == Set(["com.example.parent.helper"]))
        #expect(result.updatedJournal["com.google.geminimacos"] == true)

        // When Gemini launcher is later unhidden (moved to alwaysShown), the parent entry restores cleanly.
        let unhidden = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: decoded,
                desiredHiddenBundles: ["com.example.foo", "com.example.bare"],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [
                    "com.example.foo": "/Applications/Foo.app/Contents/MacOS/FooHelper",
                    "com.example.bare": "/usr/local/bin/bare-agent"
                ],
                alwaysShownBundles: ["com.example.parent", "com.google.GeminiMacOS.launcher", "com.google.GeminiMacOS"],
                existingJournal: result.updatedJournal
            )
        )
        let decodedUnhidden = try #require(unhidden.updatedValue as? [[String: Any]])
        #expect((decodedUnhidden[2]["isAllowed"] as? Bool) == true)
        #expect(unhidden.updatedJournal["com.google.geminimacos"] == nil)
    }

    @Test func trackedApplicationsCodableKeyValueAlternatingSchemaTempRevealAndFullRestore() throws {
        // Exact macOS 27 Swift Codable Dictionary<TrackedApplicationLocation, TrackedApplication> layout:
        // flat alternating [Key_0, Value_0, Key_1, Value_1, ...] where Key elements have top-level `bundle` / `adhocBinary`
        // and NO `location` / `menuItemLocations`, and MUST NEVER carry `isAllowed`.
        let entries: [[String: Any]] = [
            ["bundle": ["_0": "com.crystalidea.macsfancontrol"]],
            ["location": ["bundle": ["_0": "com.crystalidea.macsfancontrol"]], "isAllowed": true],
            ["bundle": ["_0": "org.p0deje.Maccy"]],
            ["location": ["bundle": ["_0": "org.p0deje.Maccy"]], "isAllowed": true],
            ["bundle": ["_0": "com.tencent.qq"]],
            ["location": ["bundle": ["_0": "com.tencent.qq"]], "isAllowed": true],
            ["bundle": ["_0": "com.tencent.xinWeChat"]],
            ["location": ["bundle": ["_0": "com.tencent.xinWeChat"]], "isAllowed": true],
            ["bundle": ["_0": "com.google.GeminiMacOS"]],
            [
                "location": ["bundle": ["_0": "com.google.GeminiMacOS"]],
                "menuItemLocations": [["bundle": ["_0": "com.google.GeminiMacOS.launcher"]]],
                "isAllowed": true
            ],
            ["adhocBinary": ["_0": ["relative": "file:///usr/local/bin/adhoc-tray"]]],
            ["location": ["adhocBinary": ["_0": ["relative": "file:///usr/local/bin/adhoc-tray"]]], "isAllowed": true]
        ]

        let binaryBlob = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        let runningPaths = ["org.example.adhoc": "/usr/local/bin/adhoc-tray"]
        let hiddenDesired: Set<String> = [
            "com.crystalidea.macsfancontrol",
            "org.p0deje.Maccy",
            "com.tencent.qq",
            "com.tencent.xinWeChat",
            "com.google.GeminiMacOS.launcher",
            "org.example.adhoc"
        ]

        // 1. Hide all 6 apps: ONLY Value elements get isAllowed = false; Key elements stay clean!
        let hidden = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: binaryBlob,
                desiredHiddenBundles: hiddenDesired,
                protectedBundles: [],
                runningAppPathsByBundleLower: runningPaths,
                existingJournal: [:]
            )
        )
        let hiddenData = try #require(hidden.updatedValue as? Data)
        let decodedHidden = try #require(TrackedApplicationsPlistCodec.decodeEntries(from: hiddenData)?.entries)
        for keyIdx in stride(from: 0, to: decodedHidden.count, by: 2) {
            #expect(TrackedApplicationsPlistCodec.isTrackedApplicationKeyElement(decodedHidden[keyIdx]) == true)
            #expect(decodedHidden[keyIdx]["isAllowed"] == nil)
        }
        for valIdx in stride(from: 1, to: decodedHidden.count, by: 2) {
            #expect((decodedHidden[valIdx]["isAllowed"] as? Bool) == false)
        }
        #expect(TrackedApplicationsPlistCodec.verifyValueEntryStates(
            rawTrackedApplications: hiddenData,
            expectedStatesByKeyLower: hidden.appliedStatesByKeyLower
        ) == true)

        // 2. Temporary reveal for Macs Fan Control preserves journal key while setting Value entry true.
        let revealed = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: hiddenData,
                desiredHiddenBundles: hiddenDesired.subtracting(["com.crystalidea.macsfancontrol"]),
                protectedBundles: [],
                runningAppPathsByBundleLower: runningPaths,
                forceAllowBundles: ["com.crystalidea.macsfancontrol"],
                preserveJournalKeysForRestored: true,
                existingJournal: hidden.updatedJournal
            )
        )
        let decodedRevealed = try #require(TrackedApplicationsPlistCodec.decodeEntries(from: revealed.updatedValue)?.entries)
        #expect(decodedRevealed[0]["isAllowed"] == nil)
        #expect((decodedRevealed[1]["isAllowed"] as? Bool) == true)
        #expect((decodedRevealed[3]["isAllowed"] as? Bool) == false)
        #expect(revealed.updatedJournal["com.crystalidea.macsfancontrol"] == true)

        // 3. Re-hide Macs Fan Control cleanly.
        let rehidden = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: revealed.updatedValue,
                desiredHiddenBundles: hiddenDesired,
                protectedBundles: [],
                runningAppPathsByBundleLower: runningPaths,
                existingJournal: revealed.updatedJournal
            )
        )
        let decodedRehidden = try #require(TrackedApplicationsPlistCodec.decodeEntries(from: rehidden.updatedValue)?.entries)
        #expect((decodedRehidden[1]["isAllowed"] as? Bool) == false)

        // 4. Full restore on quit: EVERY Value entry returns to isAllowed = true and journal empties.
        let restored = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: rehidden.updatedValue,
                desiredHiddenBundles: [],
                protectedBundles: [],
                runningAppPathsByBundleLower: runningPaths,
                existingJournal: rehidden.updatedJournal
            )
        )
        let decodedRestored = try #require(TrackedApplicationsPlistCodec.decodeEntries(from: restored.updatedValue)?.entries)
        for keyIdx in stride(from: 0, to: decodedRestored.count, by: 2) {
            #expect(decodedRestored[keyIdx]["isAllowed"] == nil)
        }
        for valIdx in stride(from: 1, to: decodedRestored.count, by: 2) {
            #expect((decodedRestored[valIdx]["isAllowed"] as? Bool) == true)
        }
        #expect(restored.updatedJournal.isEmpty)
        #expect(TrackedApplicationsPlistCodec.verifyValueEntryStates(
            rawTrackedApplications: restored.updatedValue,
            expectedStatesByKeyLower: restored.appliedStatesByKeyLower
        ) == true)
    }

    @Test func trackedApplicationsSelfHealsPollutedKeyElementsFromV1021() throws {
        // Simulate leftover polluted v1.0.21 entries where Key elements wrongly received `isAllowed = false`.
        let polluted: [[String: Any]] = [
            ["bundle": ["_0": "com.crystalidea.macsfancontrol"], "isAllowed": false],
            ["location": ["bundle": ["_0": "com.crystalidea.macsfancontrol"]], "isAllowed": false],
            ["adhocBinary": ["_0": ["relative": "file:///usr/local/bin/helper"]], "isAllowed": false],
            ["location": ["adhocBinary": ["_0": ["relative": "file:///usr/local/bin/helper"]]], "isAllowed": false]
        ]
        let existingJournal: [String: Bool] = [
            "com.crystalidea.macsfancontrol": true,
            "/usr/local/bin/helper": true
        ]

        let healed = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: polluted,
                desiredHiddenBundles: [],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                existingJournal: existingJournal
            )
        )
        #expect(healed.didSanitizeKeyElements == true)
        let decoded = try #require(healed.updatedValue as? [[String: Any]])
        #expect(decoded[0]["isAllowed"] == nil)
        #expect((decoded[1]["isAllowed"] as? Bool) == true)
        #expect(decoded[2]["isAllowed"] == nil)
        #expect((decoded[3]["isAllowed"] as? Bool) == true)
        #expect(healed.updatedJournal.isEmpty)
        #expect(TrackedApplicationsPlistCodec.verifyValueEntryStates(
            rawTrackedApplications: decoded,
            expectedStatesByKeyLower: healed.appliedStatesByKeyLower
        ) == true)
    }

    @Test func trackedApplicationsDuplicateValueEntriesAndPendingWriteOverlay() throws {
        // Two Value entries sharing the same bundle ID (first false, second true): journal must record true,
        // hiding sets both false, and restore MUST restore BOTH to true without mid-loop journal deletion!
        let entries: [[String: Any]] = [
            ["bundle": ["_0": "com.example.dup"]],
            ["location": ["bundle": ["_0": "com.example.dup"]], "isAllowed": false],
            ["location": ["bundle": ["_0": "com.example.dup"]], "isAllowed": true]
        ]

        let hidden = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: entries,
                desiredHiddenBundles: ["com.example.dup"],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                existingJournal: [:]
            )
        )
        #expect(hidden.updatedJournal["com.example.dup"] == true)
        let decodedHidden = try #require(hidden.updatedValue as? [[String: Any]])
        #expect(decodedHidden[0]["isAllowed"] == nil)
        #expect((decodedHidden[1]["isAllowed"] as? Bool) == false)
        #expect((decodedHidden[2]["isAllowed"] as? Bool) == false)

        // Overlay pending writes onto a stale disk snapshot (Key element must stay untouched).
        let staleDisk: [[String: Any]] = [
            ["bundle": ["_0": "com.example.dup"]],
            ["location": ["bundle": ["_0": "com.example.dup"]], "isAllowed": false],
            ["location": ["bundle": ["_0": "com.example.other"]], "isAllowed": true]
        ]
        let overlaid = try #require(
            TrackedApplicationsPlistCodec.overlayPendingStates(
                rawTrackedApplications: staleDisk,
                pendingStatesByKeyLower: [
                    "com.example.dup": true,
                    "com.example.other": true
                ]
            )
        )
        let decodedOverlaid = try #require(overlaid.rawValue as? [[String: Any]])
        #expect(decodedOverlaid[0]["isAllowed"] == nil)
        #expect((decodedOverlaid[1]["isAllowed"] as? Bool) == true)
        #expect(overlaid.matchedOnDiskKeys == Set(["com.example.other"]))

        let restored = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: decodedHidden,
                desiredHiddenBundles: [],
                protectedBundles: [],
                runningAppPathsByBundleLower: [:],
                existingJournal: hidden.updatedJournal
            )
        )
        let decodedRestored = try #require(restored.updatedValue as? [[String: Any]])
        #expect(decodedRestored[0]["isAllowed"] == nil)
        #expect((decodedRestored[1]["isAllowed"] as? Bool) == true)
        #expect((decodedRestored[2]["isAllowed"] as? Bool) == true)
        #expect(restored.updatedJournal.isEmpty)
    }

    @Test func companionLauncherRespawnAndCaseInsensitiveIdentityNeverLeaksOnscreen() throws {
        // 1. Mixed-case companion matching must be case-insensitive in both directions.
        #expect(BundleIdentityMatcher.areRelated("com.google.geminimacos.launcher", "com.google.GeminiMacOS"))
        #expect(BundleIdentityMatcher.areRelated("com.google.GeminiMacOS", "com.google.geminimacos.launcher"))

        let savedSections: [String: MenuBarSection] = [
            "com.google.GeminiMacOS.launcher::Gemini": .hidden
        ]

        // 2. While launcher helper briefly exits and only main app is running, planner keeps launcher concealed.
        let planDuringRespawn = NativeHidingPlanner.computePlan(
            ownBundleID: "com.douhuabar.app",
            runningBundleIDs: ["com.google.GeminiMacOS"],
            items: [],
            savedSections: savedSections,
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: []
        )
        #expect(planDuringRespawn.concealedBundleIDs.contains("com.google.GeminiMacOS.launcher"))

        // 3. Temporary reveal (even triggered by companion bundle ID) un-conceals the launcher cleanly.
        let planDuringTempReveal = NativeHidingPlanner.computePlan(
            ownBundleID: "com.douhuabar.app",
            runningBundleIDs: ["com.google.GeminiMacOS", "com.google.GeminiMacOS.launcher"],
            items: [],
            savedSections: savedSections,
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: ["com.google.geminimacos.launcher"]
        )
        #expect(!planDuringTempReveal.concealedBundleIDs.contains("com.google.GeminiMacOS.launcher"))

        // 4. When neither launcher nor companion is running, launcher is omitted from conceal plan.
        let planWhenQuit = NativeHidingPlanner.computePlan(
            ownBundleID: "com.douhuabar.app",
            runningBundleIDs: ["com.other.app"],
            items: [],
            savedSections: savedSections,
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: []
        )
        #expect(planWhenQuit.concealedBundleIDs.isEmpty)

        // 5. TrackedApplications multi-location entry for Gemini stays isAllowed == false when system-only protected bundles are passed.
        let entries: [[String: Any]] = [
            ["bundle": ["_0": "com.google.GeminiMacOS"]],
            [
                "location": ["bundle": ["_0": "com.google.GeminiMacOS"]],
                "menuItemLocations": [
                    ["bundle": ["_0": "com.google.GeminiMacOS.launcher"]]
                ],
                "isAllowed": true
            ]
        ]
        let hidden = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: entries,
                desiredHiddenBundles: Set(planDuringRespawn.concealedBundleIDs),
                protectedBundles: NativeHidingPlanner.protectedBundleIDs,
                runningAppPathsByBundleLower: [:],
                existingJournal: [:]
            )
        )
        let encodedEntries = try #require(hidden.updatedValue as? [[String: Any]])
        #expect(encodedEntries[0]["isAllowed"] == nil)
        #expect((encodedEntries[1]["isAllowed"] as? Bool) == false)

        // 6. Localized / alternate title under same bundle ID and companion bundle ID inherit .hidden,
        // while protected system bundles return nil.
        #expect(
            MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: "com.google.GeminiMacOS.launcher",
                canonicalID: "com.google.GeminiMacOS.launcher::Gemini ステータス メニュー",
                in: savedSections
            ) == .hidden
        )
        #expect(
            MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: "com.google.GeminiMacOS",
                canonicalID: "com.google.GeminiMacOS::Gemini",
                in: savedSections
            ) == .hidden
        )
        #expect(
            MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: "com.apple.controlcenter",
                canonicalID: "com.apple.controlcenter::Clock",
                in: savedSections
            ) == nil
        )
    }

    @Test func trackedApplicationsProtectsAndSelfHealsAppleHostBundlesAndPrunesOrphans() throws {
        let entries: [[String: Any]] = [
            ["bundle": ["_0": "com.apple.Terminal"]],
            [
                "location": ["bundle": ["_0": "com.apple.Terminal"]],
                "menuItemLocations": [
                    ["adhocBinary": ["_0": ["relative": "file:///usr/local/bin/codex"]]]
                ],
                "isAllowed": false
            ],
            ["bundle": ["_0": "com.google.GeminiMacOS"]],
            [
                "location": ["bundle": ["_0": "com.google.GeminiMacOS"]],
                "menuItemLocations": [
                    ["bundle": ["_0": "com.google.GeminiMacOS.launcher"]]
                ],
                "isAllowed": true
            ],
            ["bundle": ["_0": "com.example.UnrelatedHost"]],
            [
                "location": ["bundle": ["_0": "com.example.UnrelatedHost"]],
                "menuItemLocations": [
                    ["adhocBinary": ["_0": ["relative": "file:///opt/bin/cli-tool"]]]
                ],
                "isAllowed": true
            ]
        ]

        let existingJournal: [String: Bool] = [
            "com.apple.terminal": true,
            "com.example.orphan.deleted": true
        ]

        let result = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: entries,
                desiredHiddenBundles: [
                    "com.google.GeminiMacOS.launcher",
                    "com.apple.Terminal",
                    "com.example.clitool"
                ],
                protectedBundles: NativeHidingPlanner.protectedBundleIDs,
                runningAppPathsByBundleLower: [
                    "com.apple.terminal": "/System/Applications/Utilities/Terminal.app",
                    "com.example.clitool": "/opt/bin/cli-tool"
                ],
                runningAppExecutablePathsByBundleLower: [
                    "com.apple.terminal": "/usr/local/bin/codex",
                    "com.example.clitool": "/opt/bin/cli-tool"
                ],
                existingJournal: existingJournal
            )
        )

        let decoded = try #require(result.updatedValue as? [[String: Any]])
        // 1. Polluted Apple host entry self-healed back to isAllowed == true and never concealed.
        #expect((decoded[1]["isAllowed"] as? Bool) == true)
        // 2. Gemini companion entry concealed properly.
        #expect((decoded[3]["isAllowed"] as? Bool) == false)
        // 3. Unrelated primary host app not concealed merely because child menuItemLocations matched an ad-hoc path.
        #expect((decoded[5]["isAllowed"] as? Bool) == true)
        // 4. Apple journal entry healed/removed and deleted orphan key pruned.
        #expect(result.updatedJournal["com.apple.terminal"] == nil)
        #expect(result.updatedJournal["com.example.orphan.deleted"] == nil)
        #expect(result.updatedJournal["com.google.geminimacos"] == true)
    }

    @Test func nativeHidingPlannerConcealsAlwaysShownWhenFocusModeConcealShownEnabled() {
        let own = "com.douhuabar.app"
        let lemonShown = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.LemonMonitor", itemTitle: "Lemon"),
            displayName: "Lemon",
            ownerName: "Lemon",
            bundleIdentifier: "com.tencent.LemonMonitor",
            pid: 103,
            windowID: 13,
            bounds: CodableRect(x: 1100, y: 0, width: 48, height: 24),
            section: .alwaysShown
        )
        let maccyHidden = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "org.p0deje.Maccy", itemTitle: "Maccy"),
            displayName: "Maccy",
            ownerName: "Maccy",
            bundleIdentifier: "org.p0deje.Maccy",
            pid: 101,
            windowID: 11,
            bounds: CodableRect(x: 800, y: 0, width: 24, height: 24),
            section: .hidden
        )
        let clockSystem = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.apple.controlcenter", itemTitle: "Clock", axIdentifier: "ControlCenter.Clock"),
            displayName: "Clock",
            ownerName: "ControlCenter",
            bundleIdentifier: "com.apple.controlcenter",
            pid: 100,
            windowID: 10,
            bounds: CodableRect(x: 1200, y: 0, width: 120, height: 24),
            section: .alwaysShown,
            isSystemItem: true
        )

        let plan = NativeHidingPlanner.computePlan(
            ownBundleID: own,
            runningBundleIDs: [own, "com.tencent.LemonMonitor", "org.p0deje.Maccy", "com.apple.controlcenter"],
            items: [lemonShown, maccyHidden, clockSystem],
            savedSections: [:],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: [],
            concealShown: true
        )

        #expect(plan.shouldRestrict == true)
        #expect(plan.concealedBundleIDs == Set(["com.tencent.LemonMonitor", "org.p0deje.Maccy"]))
        #expect(plan.allowedBundleIDs.contains("com.apple.controlcenter"))
        #expect(plan.allowedBundleIDs.contains(own))
        #expect(!plan.allowedBundleIDs.contains("com.tencent.LemonMonitor"))
    }

    @Test func trackedApplicationsHealsLegacyFalseJournalAndPathQuit() throws {
        let rawEntries: [[String: Any]] = [
            ["bundle": ["_0": "com.openai.codex"]],
            ["location": ["bundle": ["_0": "com.openai.codex"]], "isAllowed": false],
            ["bundle": ["_0": "com.apple.Terminal"]],
            ["location": ["bundle": ["_0": "com.apple.Terminal"]], "isAllowed": false],
            ["adhocBinary": ["_0": ["relative": "file:///Applications/AdHocHelper.app/Contents/MacOS/AdHocHelper"]]],
            ["location": ["adhocBinary": ["_0": ["relative": "file:///Applications/AdHocHelper.app/Contents/MacOS/AdHocHelper"]]], "isAllowed": false]
        ]

        // 1. Legacy journal containing `false` for `com.openai.codex`, `true` for `com.apple.terminal`,
        // and a path key for an ad-hoc app that already quit (runningAppPathsByBundleLower is empty):
        let existingJournal: [String: Bool] = [
            "com.openai.codex": false,
            "com.apple.terminal": true,
            "/applications/adhochelper.app/contents/macos/adhochelper": true
        ]

        let result = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: rawEntries,
                desiredHiddenBundles: [],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [:],
                alwaysShownBundles: [],
                forceAllowBundles: [],
                preserveJournalKeysForRestored: false,
                existingJournal: existingJournal
            )
        )

        let decoded = try #require(result.updatedValue as? [[String: Any]])
        #expect((decoded[1]["isAllowed"] as? Bool) == true)
        #expect((decoded[3]["isAllowed"] as? Bool) == true)
        #expect((decoded[5]["isAllowed"] as? Bool) == true)
        #expect(result.updatedJournal.isEmpty)

        // 2. Concealing an item that starts as `isAllowed = false` on disk with an EMPTY journal
        // MUST NOT claim ownership (respects System Settings), while `isAllowed = true -> false` MUST record `true`:
        let hideResult = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: [
                    ["bundle": ["_0": "com.openai.codex"]],
                    ["location": ["bundle": ["_0": "com.openai.codex"]], "isAllowed": false],
                    ["adhocBinary": ["_0": ["relative": "file:///Applications/AdHocHelper.app/Contents/MacOS/AdHocHelper"]]],
                    ["location": ["adhocBinary": ["_0": ["relative": "file:///Applications/AdHocHelper.app/Contents/MacOS/AdHocHelper"]]], "isAllowed": true]
                ],
                desiredHiddenBundles: ["com.openai.codex", "com.example.adhoc"],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: ["com.example.adhoc": "/Applications/AdHocHelper.app"],
                runningAppExecutablePathsByBundleLower: ["com.example.adhoc": "/Applications/AdHocHelper.app/Contents/MacOS/AdHocHelper"],
                alwaysShownBundles: [],
                forceAllowBundles: [],
                preserveJournalKeysForRestored: false,
                existingJournal: [:]
            )
        )
        #expect(hideResult.updatedJournal["com.openai.codex"] == nil)
        #expect(hideResult.updatedJournal["/applications/adhochelper.app/contents/macos/adhochelper"] == true)

        // 3. Always-shown apps at `isAllowed == false` with an EMPTY journal stay OFF during routine sync,
        // while protected Apple host apps (`com.apple.Terminal`) still self-heal to `true`,
        // and explicit `forceAllowBundles` (manual Reset Visibility) forces all requested apps back to `true`:
        let routineAlwaysShown = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: [
                    ["bundle": ["_0": "com.bjango.istatmenus.status"]],
                    ["location": ["bundle": ["_0": "com.bjango.istatmenus.status"]], "isAllowed": false],
                    ["bundle": ["_0": "com.metacubex.ClashX.meta"]],
                    ["location": ["bundle": ["_0": "com.metacubex.ClashX.meta"]], "isAllowed": false],
                    ["bundle": ["_0": "com.apple.Terminal"]],
                    ["location": ["bundle": ["_0": "com.apple.Terminal"]], "isAllowed": false]
                ],
                desiredHiddenBundles: [],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [:],
                alwaysShownBundles: ["com.bjango.istatmenus.status", "com.metacubex.ClashX.meta"],
                forceAllowBundles: [],
                preserveJournalKeysForRestored: false,
                existingJournal: [:]
            )
        )
        let decodedRoutine = try #require(routineAlwaysShown.updatedValue as? [[String: Any]])
        #expect((decodedRoutine[1]["isAllowed"] as? Bool) == false)
        #expect((decodedRoutine[3]["isAllowed"] as? Bool) == false)
        #expect((decodedRoutine[5]["isAllowed"] as? Bool) == true)

        let forcedAll = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: decodedRoutine,
                desiredHiddenBundles: [],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [:],
                alwaysShownBundles: [],
                forceAllowBundles: ["com.bjango.istatmenus.status", "com.metacubex.ClashX.meta"],
                preserveJournalKeysForRestored: false,
                existingJournal: [:]
            )
        )
        let decodedForcedAll = try #require(forcedAll.updatedValue as? [[String: Any]])
        #expect((decodedForcedAll[1]["isAllowed"] as? Bool) == true)
        #expect((decodedForcedAll[3]["isAllowed"] as? Bool) == true)
        #expect(routineAlwaysShown.updatedJournal.isEmpty)
        #expect(forcedAll.updatedJournal.isEmpty)
    }

    @Test func barProfileCustomItemOrderSortingAndLegacyDecode() throws {
        // Legacy profile JSON without `itemOrder` decodes cleanly with empty array.
        let legacyData = Data("""
        {"id":"11111111-1111-1111-1111-111111111111","name":"Legacy"}
        """.utf8)
        let decoded = try JSONDecoder().decode(BarProfile.self, from: legacyData)
        #expect(decoded.itemOrder.isEmpty)

        let a = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.test.a", itemTitle: "Alpha"),
            displayName: "Alpha",
            ownerName: "Alpha",
            bundleIdentifier: "com.test.a",
            pid: 1,
            windowID: 0,
            bounds: CodableRect(x: 100, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let b = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.test.b", itemTitle: "Beta"),
            displayName: "Beta",
            ownerName: "Beta",
            bundleIdentifier: "com.test.b",
            pid: 2,
            windowID: 0,
            bounds: CodableRect(x: 200, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let c = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.test.c", itemTitle: "Gamma"),
            displayName: "Gamma",
            ownerName: "Gamma",
            bundleIdentifier: "com.test.c",
            pid: 3,
            windowID: 0,
            bounds: CodableRect(x: 300, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )

        var profile = decoded
        profile.itemOrder = [c.key.canonicalID, a.key.canonicalID]
        let sorted = profile.sortItems([a, b, c])
        #expect(sorted.map(\.displayName) == ["Gamma", "Alpha", "Beta"])
    }

    @Test func externalOrganizerPlistImportIceAndBartender() throws {
        let store = PersistenceStore()
        let base = DouhuaBarSettings.defaultSettings(language: .en)
        let tmpDir = FileManager.default.temporaryDirectory
        let plistURL = tmpDir.appendingPathComponent("test_import_\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: plistURL) }

        let dict: [String: Any] = [
            "ShowOnHover": true,
            "ShowOnHoverDelay": 0.45,
            "ShowOnScroll": false,
            "UseIceBar": true,
            "ShowIceIcon": false,
            "AutoRehide": true,
            "RehideInterval": 15.0,
            "BartenderItems": [
                "status:org.p0deje.Maccy::Item-0": 1,
                "com.crystalidea.macsfancontrol": "alwaysHide",
                "com.tencent.LemonMonitor": ["visibility": 0],
                "com.surteesstudios.Bartender": 1
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        try data.write(to: plistURL)

        let imported = try store.importFromExternalOrganizerPlist(at: plistURL, into: base)
        #expect(imported.enableHoverTrigger == true)
        #expect(imported.hoverTriggerDelayMs == 450)
        #expect(imported.enableScrollTrigger == false)
        #expect(imported.hideMainStatusIcon == true)
        #expect(imported.primaryClickAction == .floatingBar)
        #expect(imported.activeProfile.preferFloatingBar == true)
        #expect(imported.activeProfile.autoCollapseEnabled == true)
        #expect(imported.activeProfile.autoCollapseDelay == 15.0)
        #expect(imported.activeProfile.itemSections["org.p0deje.Maccy::Item-0"] == .hidden)
        #expect(imported.activeProfile.itemSections["com.crystalidea.macsfancontrol::default"] == .alwaysHidden)
        #expect(imported.activeProfile.itemSections["com.tencent.LemonMonitor::default"] == .alwaysShown)
        #expect(imported.activeProfile.itemSections["com.surteesstudios.Bartender::default"] == nil)
    }

    @Test func trackedApplicationsJournalPreservedAcrossSharedMenuItemLocationsAndQuitRestoresQQ() throws {
        let rawEntries: [[String: Any]] = [
            ["bundle": ["_0": "com.tencent.qq"]],
            ["location": ["bundle": ["_0": "com.tencent.qq"]], "isAllowed": true],
            ["bundle": ["_0": "com.apple.Terminal"]],
            [
                "location": ["bundle": ["_0": "com.apple.Terminal"]],
                "menuItemLocations": [["bundle": ["_0": "com.tencent.qq"]]],
                "isAllowed": true
            ],
            ["bundle": ["_0": "dev.warp.warp-stable"]],
            [
                "location": ["bundle": ["_0": "dev.warp.warp-stable"]],
                "menuItemLocations": [["bundle": ["_0": "com.tencent.qq"]]],
                "isAllowed": true
            ],
            ["bundle": ["_0": "org.p0deje.Maccy"]],
            ["location": ["bundle": ["_0": "org.p0deje.Maccy"]], "isAllowed": true]
        ]

        // 1. Hide QQ + Maccy: QQ entry & Maccy entry become false; Terminal & Warp stay true;
        //    AND BOTH "com.tencent.qq" and "org.p0deje.maccy" MUST remain in updatedJournal!
        let hideResult = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: rawEntries,
                desiredHiddenBundles: ["com.tencent.qq", "org.p0deje.Maccy"],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [:],
                alwaysShownBundles: ["dev.warp.warp-stable"],
                forceAllowBundles: [],
                preserveJournalKeysForRestored: false,
                existingJournal: [:]
            )
        )
        let afterHide = try #require(hideResult.updatedValue as? [[String: Any]])
        #expect((afterHide[1]["isAllowed"] as? Bool) == false)
        #expect((afterHide[3]["isAllowed"] as? Bool) == true)
        #expect((afterHide[5]["isAllowed"] as? Bool) == true)
        #expect((afterHide[7]["isAllowed"] as? Bool) == false)
        #expect(hideResult.updatedJournal["com.tencent.qq"] == true)
        #expect(hideResult.updatedJournal["org.p0deje.maccy"] == true)

        // 2. Subsequent quit restore clears both back to `isAllowed == true` and empties updatedJournal.
        let restoreResult = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: afterHide,
                desiredHiddenBundles: [],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [:],
                alwaysShownBundles: [],
                forceAllowBundles: [],
                preserveJournalKeysForRestored: false,
                existingJournal: hideResult.updatedJournal
            )
        )
        let afterRestore = try #require(restoreResult.updatedValue as? [[String: Any]])
        #expect((afterRestore[1]["isAllowed"] as? Bool) == true)
        #expect((afterRestore[3]["isAllowed"] as? Bool) == true)
        #expect((afterRestore[5]["isAllowed"] as? Bool) == true)
        #expect((afterRestore[7]["isAllowed"] as? Bool) == true)
        #expect(restoreResult.updatedJournal.isEmpty)

        // 3. Defense-in-depth: partial journal containing only Maccy + forceAllowBundles containing QQ
        //    MUST restore QQ as well.
        let partialRestore = try #require(
            TrackedApplicationsPlistCodec.applyDesiredHiddenBundles(
                rawTrackedApplications: afterHide,
                desiredHiddenBundles: [],
                protectedBundles: ["com.douhuabar.app"],
                runningAppPathsByBundleLower: [:],
                runningAppExecutablePathsByBundleLower: [:],
                alwaysShownBundles: [],
                forceAllowBundles: ["com.tencent.qq"],
                preserveJournalKeysForRestored: false,
                existingJournal: ["org.p0deje.maccy": true]
            )
        )
        let afterPartial = try #require(partialRestore.updatedValue as? [[String: Any]])
        #expect((afterPartial[1]["isAllowed"] as? Bool) == true)
        #expect((afterPartial[7]["isAllowed"] as? Bool) == true)
        #expect(partialRestore.updatedJournal.isEmpty)
    }

    @Test func multiInstanceCanonicalIDHelpersAndSectionInheritance() {
        #expect(MenuBarIdentityReconciler.isMultiInstanceCanonicalID("com.tencent.qq::QQ") == false)
        #expect(MenuBarIdentityReconciler.isMultiInstanceCanonicalID("com.tencent.qq::QQ#slot1") == false)
        #expect(MenuBarIdentityReconciler.isMultiInstanceCanonicalID("com.tencent.qq::QQ#inst2") == true)
        #expect(MenuBarIdentityReconciler.isMultiSlotCanonicalID("com.tencent.qq::QQ#inst2") == true)
        #expect(MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: "com.tencent.qq::QQ#inst2") == "com.tencent.qq::QQ")
        #expect(MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: "com.tencent.qq::QQ") == "com.tencent.qq::QQ")
        #expect(MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: "com.tencent.qq::QQ#inst2") == 2)
        #expect(MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: "com.tencent.qq::QQ#inst3") == 3)
        #expect(MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: "com.tencent.qq::QQ#inst1") == nil)
        #expect(MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: "com.tencent.qq::QQ") == nil)

        #expect(
            MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: "com.tencent.qq",
                canonicalID: "com.tencent.qq::QQ#inst2",
                in: ["com.tencent.qq::QQ": .hidden]
            ) == .hidden
        )
        #expect(
            MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: "com.tencent.qq",
                canonicalID: "com.tencent.qq::QQ#inst2",
                in: ["com.tencent.qq::QQ": .alwaysHidden]
            ) == .alwaysHidden
        )
        #expect(
            MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: "com.tencent.qq",
                canonicalID: "com.tencent.qq::QQ#inst2",
                in: ["com.tencent.qq::QQ": .alwaysShown]
            ) == .alwaysShown
        )
    }

    @Test func knownTopologyPersistencePreservesMultiIconTemplatesAndStripsMultiInstanceClones() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DouhuaBarTopologyTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = PersistenceStore(fileURL: tmpDir.appendingPathComponent("config.v1.json"))

        let input: [String: [PersistedStatusItemTemplate]] = [
            "eu.exelban.Stats": [
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(bundleIdentifier: "eu.exelban.Stats", itemTitle: "CPU"),
                    displayName: "CPU",
                    ownerName: "Stats",
                    bundleIdentifier: "eu.exelban.Stats"
                ),
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(bundleIdentifier: "eu.exelban.Stats", itemTitle: "RAM"),
                    displayName: "RAM",
                    ownerName: "Stats",
                    bundleIdentifier: "eu.exelban.Stats"
                )
            ],
            "com.example.tool": [
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(bundleIdentifier: "com.example.tool", itemTitle: "Tool"),
                    displayName: "Tool",
                    ownerName: "Tool",
                    bundleIdentifier: "com.example.tool"
                ),
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(bundleIdentifier: "com.example.tool", itemTitle: "Tool", axIdentifier: "Tool#slot1"),
                    displayName: "Tool",
                    ownerName: "Tool",
                    bundleIdentifier: "com.example.tool"
                ),
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(bundleIdentifier: "com.example.tool", itemTitle: "Tool", axIdentifier: "Tool#inst2"),
                    displayName: "Tool #2",
                    ownerName: "Tool",
                    bundleIdentifier: "com.example.tool"
                )
            ],
            "com.apple.controlcenter": [
                PersistedStatusItemTemplate(
                    key: MenuBarItemKey(bundleIdentifier: "com.apple.controlcenter", itemTitle: "Clock"),
                    displayName: "Clock",
                    ownerName: "Control Center",
                    bundleIdentifier: "com.apple.controlcenter"
                )
            ]
        ]

        store.saveKnownTopology(input)
        let loaded = store.loadKnownTopology()
        #expect(loaded["com.apple.controlcenter"] == nil)
        #expect(loaded["eu.exelban.stats"]?.map(\.key.canonicalID) == ["eu.exelban.Stats::CPU", "eu.exelban.Stats::RAM"])
        #expect(loaded["com.example.tool"]?.map(\.key.canonicalID) == ["com.example.tool::Tool", "com.example.tool::Tool#slot1"])
    }

    @Test func barProfileSortItemsKeepsMultiInstanceAndOffscreenSiblingsAdjacent() {
        let qq1 = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.qq", itemTitle: "QQ"),
            displayName: "QQ",
            ownerName: "QQ",
            bundleIdentifier: "com.tencent.qq",
            pid: 64404,
            windowID: 0,
            bounds: CodableRect(x: -100, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let qq2 = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.qq", itemTitle: "QQ", axIdentifier: "QQ#inst2"),
            displayName: "QQ #2",
            ownerName: "QQ",
            bundleIdentifier: "com.tencent.qq",
            pid: 67774,
            windowID: 0,
            bounds: CodableRect(x: 1280, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let maccy = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "org.p0deje.Maccy", itemTitle: "Maccy"),
            displayName: "Maccy",
            ownerName: "Maccy",
            bundleIdentifier: "org.p0deje.Maccy",
            pid: 79496,
            windowID: 0,
            bounds: CodableRect(x: 1100, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let wechat = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.xinWeChat", itemTitle: "WeChat"),
            displayName: "WeChat",
            ownerName: "WeChat",
            bundleIdentifier: "com.tencent.xinWeChat",
            pid: 900,
            windowID: 0,
            bounds: CodableRect(x: 1350, y: 0, width: 24, height: 24),
            section: .hidden,
            isOffscreen: true
        )

        var profile = BarProfile(name: "Test")
        #expect(profile.sortItems([wechat, qq2, maccy, qq1]).map(\.displayName) == ["Maccy", "QQ", "QQ #2", "WeChat"])

        profile.itemOrder = [qq1.key.canonicalID, wechat.key.canonicalID, maccy.key.canonicalID]
        #expect(profile.sortItems([maccy, qq2, wechat, qq1]).map(\.displayName) == ["QQ", "QQ #2", "WeChat", "Maccy"])
    }

    @Test func diagnosticRecorderSkipsAutoclosureWhenDisabledAndPersistsAcrossRotation() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("douhuabar-diag-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let recorder = DiagnosticRecorder(
            logsDirectoryURL: tmpDir,
            initialEnabled: false,
            maxBufferedEvents: 16,
            maxFileBytes: 1200
        )

        var evaluatedMessage = false
        var evaluatedMeta = false
        recorder.record(
            .scan,
            { evaluatedMessage = true; return "should not evaluate" }(),
            metadata: { evaluatedMeta = true; return ["k": "v"] }()
        )
        #expect(evaluatedMessage == false)
        #expect(evaluatedMeta == false)
        #expect(recorder.currentStatus().sessionEventCount == 0)
        #expect(!FileManager.default.fileExists(atPath: recorder.traceFileURL.path))

        let localHome = FileManager.default.homeDirectoryForCurrentUser.path
        recorder.setEnabled(true, persistToDefaults: false)
        for i in 1...24 {
            recorder.record(
                .activation,
                level: i % 5 == 0 ? .warn : .info,
                "Event \(i) at \(localHome)/Documents/test.txt",
                metadata: ["path": "\(localHome)/Library/Logs/item-\(i).log"]
            )
        }
        recorder.flushSync()

        let status = recorder.currentStatus()
        #expect(status.isEnabled == true)
        #expect(status.bufferedEventCount == 16)
        #expect(status.diskBytes > 0)
        #expect(FileManager.default.fileExists(atPath: recorder.previousTraceFileURL.path))

        // Simulate app restart reading from disk only.
        let reloaded = DiagnosticRecorder(
            logsDirectoryURL: tmpDir,
            initialEnabled: false,
            maxBufferedEvents: 16,
            maxFileBytes: 1200
        )
        let exported = reloaded.exportEventsSnapshot(maxCount: 100)
        #expect(exported.count >= 6)
        #expect(exported.contains { $0.message.contains("Event 24") })
        let sample = exported.last!
        #expect(!sample.message.contains(localHome))
        #expect(sample.message.contains("~/Documents/test.txt"))
        #expect(sample.metadata["path"]?.contains("~/Library/Logs/item-24.log") == true)
        #expect(sample.formattedLine().contains("[activation]"))

        recorder.clearAll()
        #expect(recorder.currentStatus().sessionEventCount == 0)
        #expect(recorder.currentStatus().diskBytes == 0)
        #expect(!FileManager.default.fileExists(atPath: recorder.traceFileURL.path))
        #expect(!FileManager.default.fileExists(atPath: recorder.previousTraceFileURL.path))
    }

    @Test func diagnosticPrivacyRedactorAndSettingsBackwardCompatibility() throws {
        let redacted = DiagnosticPrivacyRedactor.redactPaths(
            in: "Loaded /Users/TestUser/Library/Application Support/DouhuaBar/config.v1.json and /users/testuser/Desktop/a.aiff",
            homePath: "/Users/TestUser",
            userName: "TestUser"
        )
        #expect(!redacted.lowercased().contains("/users/testuser"))
        #expect(redacted.contains("~/Library/Application Support/DouhuaBar/config.v1.json"))
        #expect(redacted.contains("~/Desktop/a.aiff"))

        var settings = DouhuaBarSettings.defaultSettings()
        settings.toppingCustomSoundPath = "/Users/TestUser/Music/ping.wav"
        let sanitized = DiagnosticPrivacyRedactor.sanitizedSettings(
            settings,
            homePath: "/Users/TestUser",
            userName: "TestUser"
        )
        #expect(sanitized.toppingCustomSoundPath == "~/Music/ping.wav")

        // Verify older config JSON lacking diagnosticCaptureEnabled decodes cleanly to false.
        let encoder = JSONEncoder()
        let rawData = try encoder.encode(settings)
        var obj = try JSONSerialization.jsonObject(with: rawData) as! [String: Any]
        obj.removeValue(forKey: "diagnosticCaptureEnabled")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: legacyData)
        #expect(decoded.diagnosticCaptureEnabled == false)
    }

    @Test("TextInputMenuAgent legacy input-source keys migrate to a single stable canonical ID")
    func textInputMenuAgentCanonicalMigration() {
        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: "com.apple.TextInputMenuAgent::ABC")
                == "com.apple.TextInputMenuAgent::TextInputMenuAgent.InputSource"
        )
        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: "com.apple.TextInputMenuAgent::拼音 – 簡体字")
                == "com.apple.TextInputMenuAgent::TextInputMenuAgent.InputSource"
        )
        #expect(
            MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: "com.apple.TextInputMenuAgent::TextInputMenuAgent.InputSource")
                == nil
        )
    }

    @Test("Direct companion helper matching avoids sibling collisions and exempts helper under launch grace")
    func directCompanionHelperMatchingAndLaunchGraceExemption() {
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.electron.lark", "com.electron.lark.helper") == true)
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.electron.lark.helper", "com.electron.lark") == true)
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.google.GeminiMacOS", "com.google.GeminiMacOS.launcher") == true)
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.bjango.istatmenus.status", "com.bjango.istatmenus.weather") == false)
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.tencent.qqchat.kit", "com.tencent.qqchat.other") == false)
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.apple.Safari", "com.apple.finder") == false)
        #expect(BundleIdentityMatcher.isDirectCompanionHelper("com.electron.lark", "com.electron") == false)
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.electron.helper") == nil)

        let plan = NativeHidingPlanner.computePlan(
            ownBundleID: "com.douhuabar.app",
            runningBundleIDs: ["com.douhuabar.app", "com.electron.lark"],
            items: [],
            savedSections: ["com.electron.lark.helper::Lark Helper": .hidden],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: [],
            extraAllowedBundleIDs: ["com.electron.lark"]
        )
        #expect(!plan.concealedBundleIDs.contains("com.electron.lark.helper"))
        #expect(plan.shouldRestrict == false)

        // When another hidden app keeps restriction active, the companion helper must be explicitly allowed.
        let planWithOtherHidden = NativeHidingPlanner.computePlan(
            ownBundleID: "com.douhuabar.app",
            runningBundleIDs: ["com.douhuabar.app", "com.electron.lark", "org.p0deje.Maccy"],
            items: [],
            savedSections: [
                "com.electron.lark.helper::Lark Helper": .hidden,
                "org.p0deje.Maccy::Maccy": .hidden
            ],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: [],
            extraAllowedBundleIDs: ["com.electron.lark"]
        )
        #expect(planWithOtherHidden.shouldRestrict == true)
        #expect(!planWithOtherHidden.concealedBundleIDs.contains("com.electron.lark.helper"))
        #expect(planWithOtherHidden.allowedBundleIDs.contains("com.electron.lark.helper"))
        #expect(planWithOtherHidden.concealedBundleIDs.contains("org.p0deje.Maccy"))
    }

    @Test("MenuBarLaunchFilter ignores background system agents, extensions, and unsaved prohibited daemons")
    func menuBarLaunchFilterIgnoresBackgroundSystemAgentsAndExtensions() {
        let own = "com.douhuabar.app"
        let ignoredCases: [(String?, String?, Bool, Bool)] = [
            ("com.apple.accessibility.AXVisualSupportAgent", "/System/Library/CoreServices/AXVisualSupportAgent.app", false, false),
            ("com.apple.LinkedNotesUIService", "/System/Library/Frameworks/PaperKit.framework/Contents/LinkedNotesUIService.app", false, false),
            ("com.apple.WebKit.WebContent", "/System/Volumes/Preboot/WebContent.xpc", false, false),
            ("com.apple.Safari", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", false, false),
            ("com.apple.MenuBarAgent", "/System/Library/CoreServices/MenuBarAgent.app", false, false),
            ("", "/Applications/Foo.app", false, false),
            (nil, "/Applications/Foo.app", false, false),
            ("com.vendor.widget", "/Applications/iStatistica Pro.app/Contents/PlugIns/Widget.appex", false, false),
            ("com.vendor.daemon", "/Library/PrivilegedHelperTools/vendor-daemon", true, false),
            ("com.douhuabar.app", "/Applications/Douhua Bar.app", false, true)
        ]
        for (bid, path, isProhibited, hasRule) in ignoredCases {
            #expect(
                MenuBarLaunchFilter.shouldIgnoreLaunch(
                    bundleIdentifier: bid,
                    bundlePath: path,
                    isProhibitedPolicy: isProhibited,
                    ownBundleIdentifier: own,
                    hasSavedRuleOrCompanion: hasRule
                ) == true
            )
        }

        let allowedCases: [(String?, String?, Bool, Bool)] = [
            ("jp.naver.line.mac", "/Applications/LINE.app", false, false),
            ("com.electron.lark", "/Applications/Feishu.app", false, false),
            ("com.electron.lark.helper", "/Applications/Feishu.app/Contents/Helpers/Lark Helper.app", true, true),
            ("org.p0deje.Maccy", "/Applications/Maccy.app", false, false),
            ("com.apple.TextInputMenuAgent", "/System/Library/CoreServices/TextInputMenuAgent.app", false, false)
        ]
        for (bid, path, isProhibited, hasRule) in allowedCases {
            #expect(
                MenuBarLaunchFilter.shouldIgnoreLaunch(
                    bundleIdentifier: bid,
                    bundlePath: path,
                    isProhibitedPolicy: isProhibited,
                    ownBundleIdentifier: own,
                    hasSavedRuleOrCompanion: hasRule
                ) == false
            )
        }
    }

    @Test("MenuBarLiveActivityClassifier detects compact vs expanded pills and skips popover leaves")
    func liveActivityClassifierAndSafety() {
        // Compact macOS 27.3 AXVisualSupportAgent Live Activity pill
        #expect(
            MenuBarLiveActivityClassifier.isLiveActivityMetadata(
                subrole: "AXLiveActivity",
                identifier: "live-activity-pill-com.apple.accessibility.AXVisualSupportAgent"
            ) == true
        )
        #expect(
            MenuBarLiveActivityClassifier.isExpandedLiveActivityOrPopover(
                role: "AXMenuBarItem",
                subrole: "AXLiveActivity",
                identifier: "live-activity-pill-com.apple.accessibility.AXVisualSupportAgent",
                frame: CGRect(x: 1062, y: 7.5, width: 49, height: 24)
            ) == false
        )

        // Expanded Live Activity pill or popover sheet below menu bar band
        #expect(
            MenuBarLiveActivityClassifier.isExpandedLiveActivityOrPopover(
                role: "AXMenuBarItem",
                subrole: "AXLiveActivity",
                identifier: "live-activity-pill-com.apple.accessibility.AXVisualSupportAgent",
                frame: CGRect(x: 920, y: 7.5, width: 190, height: 24)
            ) == true
        )
        #expect(
            MenuBarLiveActivityClassifier.isExpandedLiveActivityOrPopover(
                role: "AXGroup",
                subrole: "",
                identifier: "",
                frame: CGRect(x: 900, y: 40, width: 280, height: 180)
            ) == true
        )

        // Popover leaf button/text under MenuBarAgent must be skipped;
        // real menu bar items and in-band AXButton overflow chevrons (`<<`) must pass.
        #expect(
            MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                role: "AXButton",
                subrole: "",
                identifier: "",
                frame: CGRect(x: 940, y: 80, width: 120, height: 28)
            ) == true
        )
        #expect(
            MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                role: "AXButton",
                subrole: "",
                identifier: "MenuBarOverflowButton",
                frame: CGRect(x: 1020, y: 7.5, width: 22, height: 24)
            ) == false
        )
        #expect(
            MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                role: "AXMenuBarItem",
                subrole: "AXMenuExtra",
                identifier: "ControlCenter.Clock",
                frame: CGRect(x: 1615, y: 8.5, width: 161, height: 22)
            ) == false
        )

        // Strip capture must block during Live Activity expansion or transition animation
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: false,
                isOverflowExpanded: false,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: true,
                isLiveActivityExpanded: true,
                isLiveActivityTransitioning: false
            ) == .blockAll
        )
        #expect(
            MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
                sawOverflowIndicator: false,
                isOverflowExpanded: false,
                isAllExpandedForOrganizing: false,
                allowUncachedDuringOverflow: true,
                isLiveActivityExpanded: false,
                isLiveActivityTransitioning: true
            ) == .blockAll
        )
    }

    @Test("MenuBarVisualSignatureNormalizer stabilizes telemetry numbers while keeping state changes")
    func visualSignatureNormalizer() {
        let sig1 = MenuBarVisualSignatureNormalizer.normalizedSignature(
            title: "下载 7.08 MB/s, 上传 121.27 KB/s",
            description: "",
            width: 83.0
        )
        let sig2 = MenuBarVisualSignatureNormalizer.normalizedSignature(
            title: "下载 0.12 MB/s, 上传 4.50 KB/s",
            description: "",
            width: 84.0
        )
        #expect(sig1 == sig2)

        // Distinct semantic states (e.g. Focus modes) must still produce different signatures
        let focusSleep = MenuBarVisualSignatureNormalizer.normalizedSignature(
            title: "",
            description: "睡眠",
            width: 22.0
        )
        let focusWork = MenuBarVisualSignatureNormalizer.normalizedSignature(
            title: "",
            description: "仕事",
            width: 22.0
        )
        #expect(focusSleep != focusWork)
    }

    @Test("MenuBarLiveActivityClassifier.stateSignature ignores horizontal shifts while detecting expansion or width changes")
    func liveActivityStateSignaturePositionInvariant() {
        let shiftedLeft = MenuBarLiveActivityClassifier.stateSignature(
            isExpanded: false,
            compactFrames: [CGRect(x: 1040, y: 0, width: 48, height: 24)]
        )
        let shiftedRight = MenuBarLiveActivityClassifier.stateSignature(
            isExpanded: false,
            compactFrames: [CGRect(x: 1176, y: 0, width: 48, height: 24)]
        )
        #expect(shiftedLeft == shiftedRight)

        let expanded = MenuBarLiveActivityClassifier.stateSignature(
            isExpanded: true,
            compactFrames: [CGRect(x: 1176, y: 0, width: 48, height: 24)]
        )
        #expect(shiftedRight != expanded)

        let widerPill = MenuBarLiveActivityClassifier.stateSignature(
            isExpanded: false,
            compactFrames: [CGRect(x: 1176, y: 0, width: 88, height: 24)]
        )
        #expect(shiftedRight != widerPill)
    }

    @Test("PersistenceStore.loadWithRecovery backs up corrupt JSON and empty profiles decode safely")
    func corruptConfigBackupAndEmptyProfilesSafeDecode() throws {
        // 1. Empty profiles array with missing activeProfileId must not crash
        let emptyProfilesJSON = Data(#"{"profiles":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: emptyProfilesJSON)
        #expect(!decoded.profiles.isEmpty)
        #expect(decoded.profiles.contains(where: { $0.id == decoded.activeProfileId }))
        #expect(BarProfile.autoCollapseDelayRange == 2...120)

        // 2. Corrupt config file must be backed up before returning defaults
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DouhuaBarCorruptRecovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let configURL = tempDir.appendingPathComponent("config.v1.json")
        try Data("{not valid json".utf8).write(to: configURL)

        let store = PersistenceStore(fileURL: configURL)
        let recovery = store.loadWithRecovery()
        #expect(recovery.failed == true)
        #expect(recovery.backupURL != nil)
        if let backupURL = recovery.backupURL {
            #expect(FileManager.default.fileExists(atPath: backupURL.path))
            #expect(backupURL.lastPathComponent.hasPrefix("config.corrupt-"))
        }
        #expect(!recovery.settings.profiles.isEmpty)

        // 3. Localized URL confirm & corrupt config strings in Japanese
        let ja = L10n(language: .ja)
        #expect(ja.cancelBtn == "キャンセル")
        #expect(ja.urlConfirmTitle(ja.urlActionReset).contains("メニューバーのリセット"))
    }

    @Test func diagnosticPrivacyRedactorHashesMenuTitlesByDefaultAndAllowsExplicitRawOptIn() throws {
        let secretTitle = "Private Meeting - user@example.com"
        let homePath = "/Users/alice"
        let redactedText = DiagnosticPrivacyRedactor.redactMenuText(
            secretTitle,
            includeRaw: false,
            homePath: homePath,
            userName: "alice"
        )
        #expect(!redactedText.contains("Private Meeting"))
        #expect(!redactedText.contains("user@example.com"))
        #expect(redactedText.hasPrefix("<redacted len="))
        #expect(redactedText.contains("hash="))

        let rawOptIn = DiagnosticPrivacyRedactor.redactMenuText(
            "Track at /Users/alice/Music/song.mp3",
            includeRaw: true,
            homePath: homePath,
            userName: "alice"
        )
        #expect(rawOptIn == "Track at ~/Music/song.mp3")

        let secretCID = "com.example.player::Now Playing - Secret Track"
        let redactedCID = DiagnosticPrivacyRedactor.redactCanonicalID(
            secretCID,
            includeRaw: false,
            homePath: homePath,
            userName: "alice"
        )
        #expect(redactedCID.hasPrefix("com.example.player::hash:"))
        #expect(!redactedCID.contains("Secret Track"))

        var settings = DouhuaBarSettings.defaultSettings(language: .en)
        settings.toppingCustomSoundPath = "/Users/alice/Sounds/ping.wav"
        settings.profiles[0].itemSections[secretCID] = .hidden
        settings.profiles[0].itemOrder = [secretCID]
        settings.profiles[0].groups = [BarItemGroup(name: "Secret Work", canonicalIDs: [secretCID])]
        settings.showForUpdates.watchedCanonicalIDs = [secretCID]
        settings.itemClickCounts = [secretCID: 7]

        let sanitized = DiagnosticPrivacyRedactor.sanitizedSettings(
            settings,
            includeRawMenuTitles: false,
            homePath: homePath,
            userName: "alice"
        )
        #expect(sanitized.toppingCustomSoundPath == "~/Sounds/ping.wav")
        #expect(sanitized.profiles[0].itemSections[secretCID] == nil)
        #expect(sanitized.profiles[0].itemSections[redactedCID] == .hidden)
        #expect(sanitized.profiles[0].itemOrder == [redactedCID])
        #expect(sanitized.profiles[0].groups[0].name.hasPrefix("<redacted len="))
        #expect(sanitized.profiles[0].groups[0].canonicalIDs == [redactedCID])
        #expect(sanitized.showForUpdates.watchedCanonicalIDs == [redactedCID])
        #expect(sanitized.itemClickCounts[redactedCID] == 7)

        let rawSettings = DiagnosticPrivacyRedactor.sanitizedSettings(
            settings,
            includeRawMenuTitles: true,
            homePath: homePath,
            userName: "alice"
        )
        #expect(rawSettings.toppingCustomSoundPath == "~/Sounds/ping.wav")
        #expect(rawSettings.profiles[0].itemSections[secretCID] == .hidden)
    }

    @Test func settingsDecodingClampsExtremeNumericValuesAndCapsSpacers() throws {
        let json = """
        {
          "activeProfileId": "11111111-1111-1111-1111-111111111111",
          "profiles": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "\(String(repeating: "A", count: 120))",
              "autoCollapseDelay": 99999.0
            }
          ],
          "customMainIconText": "123456789012",
          "floatingBarCornerRadius": -50.0,
          "floatingBarIconSize": 999.0,
          "hoverTriggerDelayMs": 5,
          "toppingSoundVolume": 9.5,
          "menuBarStyling": {
            "isEnabled": true,
            "style": "separatePills",
            "tintHex": "#000000",
            "opacity": 4.2,
            "cornerRadius": 100.0,
            "showBorderHighlight": true
          },
          "showForUpdates": {
            "isEnabled": true,
            "revealSeconds": 0.1,
            "watchedCanonicalIDs": []
          },
          "spacers": [
            {"id":"00000000-0000-0000-0000-000000000001","isEnabled":true,"style":"blank","width":1,"customText":"abcdefghij"},
            {"id":"00000000-0000-0000-0000-000000000002","isEnabled":true,"style":"blank","width":500,"customText":"ok"},
            {"id":"00000000-0000-0000-0000-000000000003","isEnabled":true,"style":"blank","width":16,"customText":"x"},
            {"id":"00000000-0000-0000-0000-000000000004","isEnabled":true,"style":"blank","width":16,"customText":"x"},
            {"id":"00000000-0000-0000-0000-000000000005","isEnabled":true,"style":"blank","width":16,"customText":"x"},
            {"id":"00000000-0000-0000-0000-000000000006","isEnabled":true,"style":"blank","width":16,"customText":"x"}
          ]
        }
        """
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: Data(json.utf8))
        #expect(decoded.profiles[0].name.count == 64)
        #expect(decoded.profiles[0].autoCollapseDelay == 120.0)
        #expect(decoded.customMainIconText.count == 8)
        #expect(decoded.floatingBarCornerRadius == 8.0)
        #expect(decoded.floatingBarIconSize == 42.0)
        #expect(decoded.hoverTriggerDelayMs == 60)
        #expect(decoded.toppingSoundVolume == 1.0)
        #expect(decoded.menuBarStyling.opacity == 0.75)
        #expect(decoded.menuBarStyling.cornerRadius == 16.0)
        #expect(decoded.showForUpdates.revealSeconds == 2.0)
        #expect(decoded.spacers.count == 5)
        #expect(decoded.spacers[0].width == 8.0)
        #expect(decoded.spacers[0].customText.count == 8)
        #expect(decoded.spacers[1].width == 80.0)
    }

    @Test func hoverTriggerDelayRangeUnifiedAcrossDecodeAndPlistImport() throws {
        #expect(DouhuaBarSettings.hoverTriggerDelayRange == 60...1000)

        let lowData = Data(#"{"hoverTriggerDelayMs": 5}"#.utf8)
        let midData = Data(#"{"hoverTriggerDelayMs": 80}"#.utf8)
        let highData = Data(#"{"hoverTriggerDelayMs": 5000}"#.utf8)
        let decoder = JSONDecoder()
        #expect(try decoder.decode(DouhuaBarSettings.self, from: lowData).hoverTriggerDelayMs == 60)
        #expect(try decoder.decode(DouhuaBarSettings.self, from: midData).hoverTriggerDelayMs == 80)
        #expect(try decoder.decode(DouhuaBarSettings.self, from: highData).hoverTriggerDelayMs == 1000)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("douhuabar-hover-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = PersistenceStore(fileURL: tmpDir.appendingPathComponent("config.json"))
        let base = DouhuaBarSettings.defaultSettings()
        for (rawDelay, expectedMs) in [(0.02, 60), (0.08, 80), (3.0, 1000)] {
            let url = tmpDir.appendingPathComponent("ice-\(expectedMs).plist")
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["ShowOnHoverDelay": rawDelay],
                format: .xml,
                options: 0
            )
            try data.write(to: url)
            let imported = try store.importFromExternalOrganizerPlist(at: url, into: base)
            #expect(imported.hoverTriggerDelayMs == expectedMs)
        }
    }

    @Test func nativeOverflowPlannerSupportsNegativeXLeftMonitorItems() {
        let leftItemA = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.example.leftA", itemTitle: "Left A"),
            displayName: "Left A",
            ownerName: "Left A",
            bundleIdentifier: "com.example.leftA",
            pid: 101,
            windowID: 1,
            bounds: CodableRect(x: -420, y: 0, width: 28, height: 24),
            section: .alwaysShown,
            isOffscreen: false
        )
        let leftItemB = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.example.leftB", itemTitle: "Left B"),
            displayName: "Left B",
            ownerName: "Left B",
            bundleIdentifier: "com.example.leftB",
            pid: 102,
            windowID: 2,
            bounds: CodableRect(x: -360, y: 0, width: 28, height: 24),
            section: .alwaysShown,
            isOffscreen: false
        )
        let overflowed = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [leftItemA, leftItemB],
            allItems: [leftItemA, leftItemB],
            sawSystemOverflowIndicator: true,
            leftBarrierX: -430,
            screenMaxX: 0,
            existingOverflowBundles: [],
            protectedBundleIDs: []
        )
        #expect(overflowed.contains("com.example.leftA"))

        let yieldTarget = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.example.target", itemTitle: "Target"),
            displayName: "Target",
            ownerName: "Target",
            bundleIdentifier: "com.example.target",
            pid: 103,
            windowID: 3,
            bounds: CodableRect(x: -200, y: 0, width: 32, height: 24),
            section: .hidden,
            isOffscreen: true
        )
        let yields = NativeOverflowPlanner.computeActivationYieldBundles(
            visibleItems: [leftItemA, leftItemB],
            targetItem: yieldTarget,
            sawSystemOverflowIndicator: true,
            leftBarrierX: -430,
            screenMaxX: 0,
            protectedBundleIDs: [],
            ownBundleID: "com.douhuabar.app"
        )
        #expect(yields.contains("com.example.leftA"))
    }

    @Test("MenuBarPlatformStrategy splits legacy window-watched vs modern scene-hosted cadence")
    func platformStrategyResolution() {
        let legacy = MenuBarPlatformStrategy.resolve(osMajorVersion: 15, isMenuBarClientCoreAvailable: false)
        #expect(legacy.usesModernSceneHostedMenuBar == false)
        #expect(legacy.shouldMonitorLayer25WindowList == true)
        #expect(legacy.emptyAXCacheTTL == 65.0)
        #expect(legacy.idleFullScanIntervalMs == 60_000)
        #expect(legacy.fallbackIdleScanSkipWindow == 58.0)

        let tahoe = MenuBarPlatformStrategy.resolve(osMajorVersion: 26, isMenuBarClientCoreAvailable: false)
        #expect(tahoe.usesModernSceneHostedMenuBar == true)
        #expect(tahoe.shouldMonitorLayer25WindowList == false)
        #expect(tahoe.emptyAXCacheTTL == 28.0)
        #expect(tahoe.idleFullScanIntervalMs == 30_000)
        #expect(tahoe.fallbackIdleScanSkipWindow == 28.0)

        let coreAvailable = MenuBarPlatformStrategy.resolve(osMajorVersion: 15, isMenuBarClientCoreAvailable: true)
        #expect(coreAvailable.usesModernSceneHostedMenuBar == true)
        #expect(coreAvailable.shouldMonitorLayer25WindowList == false)
    }

    @Test("BundleIdentityMatcher rejects 4-segment sibling collisions and matches direct helpers")
    func bundleIdentityMatcherStrictness() {
        #expect(BundleIdentityMatcher.areRelated("com.google.GeminiMacOS.launcher", "com.google.GeminiMacOS") == true)
        #expect(BundleIdentityMatcher.areRelated("com.electron.lark.helper", "com.electron.lark") == true)
        #expect(BundleIdentityMatcher.areRelated("com.bjango.istatmenus.status", "com.bjango.istatmenus") == true)
        #expect(BundleIdentityMatcher.areRelated("com.microsoft.wdav.tray", "com.microsoft.wdav") == true)
        #expect(BundleIdentityMatcher.areRelated("com.electron.lark.helper", "com.electron.lark.helper.renderer") == true)
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.google.GeminiMacOS.launcher") == "com.google.GeminiMacOS")
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "io.github.author.AppA") == nil)

        #expect(BundleIdentityMatcher.areRelated("io.github.author.AppA", "io.github.author.AppB") == false)
        #expect(BundleIdentityMatcher.areRelated("com.jetbrains.intellij.ce", "com.jetbrains.pycharm.ce") == false)
        #expect(BundleIdentityMatcher.areRelated("at.obdev.littlesnitch.agent", "at.obdev.littlesnitch.networkmonitor") == false)
        #expect(BundleIdentityMatcher.areRelated("com.apple.iWork.Keynote", "com.apple.iWork.Pages") == false)
    }

    @Test("Compatibility registry, ShowForUpdates, and planners match bundle IDs case-insensitively")
    func caseInsensitiveCompatibilityAndPlanners() {
        #expect(AppCompatibilityRegistry.requiresAssertionSuspensionToReveal(bundleID: "com.setapp.desktopclient") == true)
        #expect(AppCompatibilityRegistry.isMultiSlotStatusApp(bundleID: "y93tk974at.com.bjango.istatmenus.status.mas") == true)
        #expect(AppCompatibilityRegistry.prefersPhysicalHIDClick(bundleID: "com.figma.desktop") == true)
        #expect(AppCompatibilityRegistry.isSpecialIdentityApp(bundleID: "com.google.googledrive") == true)
        #expect(AppCompatibilityRegistry.isProtectedSystemBundle("com.apple.menubaragent") == true)

        let watchCfg = ShowForUpdatesConfig(isEnabled: true, revealSeconds: 6.0, watchedCanonicalIDs: [])
        #expect(watchCfg.watches(canonicalID: "com.metacubex.clashx.meta::ClashX") == false)
        #expect(watchCfg.watches(canonicalID: "com.tencent.lemonmonitor::Lemon") == false)

        let plan = NativeHidingPlanner.computePlan(
            ownBundleID: "com.DouhuaBar.App",
            runningBundleIDs: ["com.douhuabar.app", "com.example.hidden"],
            items: [],
            savedSections: ["com.example.hidden::Hidden": .hidden],
            concealHidden: true,
            concealAlwaysHidden: true,
            temporaryRevealBundleIDs: [],
            extraAllowedBundleIDs: ["com.example.allowed"],
            extraConcealedBundleIDs: ["com.apple.MenuBarAgent", "COM.EXAMPLE.ALLOWED", "com.example.hidden"]
        )
        #expect(!plan.concealedBundleIDs.contains("com.apple.MenuBarAgent"))
        #expect(!plan.concealedBundleIDs.contains("COM.EXAMPLE.ALLOWED"))
        #expect(plan.concealedBundleIDs.contains("com.example.hidden"))
    }

    @Test("importSettings rejects empty or malformed bundles and accepts valid exports")
    func importSettingsStrictValidation() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("douhua-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = PersistenceStore(fileURL: tmpDir.appendingPathComponent("config.v1.json"))

        let emptyJSON = tmpDir.appendingPathComponent("empty.json")
        try Data("{}".utf8).write(to: emptyJSON)
        #expect(throws: (any Error).self) {
            _ = try store.importSettings(from: emptyJSON)
        }

        let badBundle = tmpDir.appendingPathComponent("bad-bundle.json")
        try Data("{\"formatVersion\":1,\"settings\":\"corrupt\"}".utf8).write(to: badBundle)
        #expect(throws: (any Error).self) {
            _ = try store.importSettings(from: badBundle)
        }

        let validSettings = DouhuaBarSettings(activeProfileId: BarProfile.defaultProfiles()[0].id, profiles: BarProfile.defaultProfiles())
        let exportURL = tmpDir.appendingPathComponent("valid-export.json")
        try store.exportSettings(validSettings, to: exportURL)
        let imported = try store.importSettings(from: exportURL)
        #expect(imported.profiles.count == validSettings.profiles.count)
    }

    @Test("AgentStatusEntry decodes minimal JSON payload with defaults")
    func agentStatusEntryMinimalDecoding() throws {
        let raw = Data("{\"id\":\"cli-1\",\"source\":\"Claude\",\"title\":\"Build finished\"}".utf8)
        let entry = try JSONDecoder().decode(AgentStatusEntry.self, from: raw)
        #expect(entry.id == "cli-1")
        #expect(entry.source == "Claude")
        #expect(entry.title == "Build finished")
        #expect(entry.state == "info")
        #expect(entry.focusBundle == "")

        let titleOnly = Data("{\"title\":\"Only Title\"}".utf8)
        let entry2 = try JSONDecoder().decode(AgentStatusEntry.self, from: titleOnly)
        #expect(!entry2.id.isEmpty)
        #expect(entry2.source == "Agent")
        #expect(entry2.title == "Only Title")
        #expect(entry2.state == "info")

        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(AgentStatusEntry.self, from: Data("{}".utf8))
        }
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(AgentStatusEntry.self, from: Data("{\"title\":\"   \"}".utf8))
        }
    }

    @Test("MenuBarLiveActivityClassifier matches macOS 27.3 capsules and rejects system extras")
    func liveActivityCapsuleClassifier() {
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "AXLiveActivity", identifier: "anything") == true)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "com.apple.AXVisualSupportAgent.pill") == true)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "com.apple.NowPlaying.menu") == true)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "RemoteControl.Session") == true)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "com.apple.controlcenter.NowPlaying") == false)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "com.apple.controlcenter.BentoBox") == false)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "ControlCenter.Clock") == false)
        #expect(MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: "", identifier: "menu-bar-overflow-indicator") == false)
    }

    @Test("MenuBarTitleSanitizer uses word boundaries for telemetry throughput keywords")
    func telemetryWordBoundaryCheck() {
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Backup 3") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Setup 2") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Group 1") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Up: 120") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Upload 5") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("下载: 34") == true)
    }

    @Test("LayoutClassifier pinyin cache and ASCII fast path preserve Chinese & English ranking")
    func pinyinCacheAndFastPath() {
        let forms1 = LayoutClassifier.pinyinForms(for: "菜单栏整理")
        let forms2 = LayoutClassifier.pinyinForms(for: "菜单栏整理")
        #expect(forms1.full == forms2.full)
        #expect(forms1.initials == forms2.initials)
        #expect(forms1.initials == "cdlzl")
        #expect(LayoutClassifier.fuzzyTextScore(query: "cdl", primary: "菜单栏", corpus: "菜单栏") > 0)
        #expect(LayoutClassifier.fuzzyTextScore(query: "菜单", primary: "菜单栏", corpus: "菜单栏") == 800)
        #expect(LayoutClassifier.fuzzyTextScore(query: "wifi", primary: "WiFi", corpus: "WiFi") == 1000)
    }

    @Test("DiagnosticPrivacyRedactor redacts profile names, triggers, frontmost app, and custom texts")
    func diagnosticSettingsFullRedaction() {
        let profile = BarProfile(name: "Secret Client Workspace", itemSections: ["com.acme.secret::Token 123": .hidden])
        let trigger = AutomationTrigger(
            name: "Work VPN Call",
            condition: .frontmostApp(bundleIdentifier: "com.acme.privateapp", appName: "Acme Private"),
            action: .switchProfile(profileId: profile.id)
        )
        var settings = DouhuaBarSettings(activeProfileId: profile.id, profiles: [profile], triggers: [trigger])
        settings.customMainIconText = "VIP"
        settings.spacers = [SpacerItemConfig(style: .customText, customText: "Boss")]

        let redacted = DiagnosticPrivacyRedactor.sanitizedSettings(settings, includeRawMenuTitles: false)
        #expect(!redacted.profiles[0].name.contains("Secret"))
        #expect(!redacted.triggers[0].name.contains("VPN"))
        #expect(!redacted.customMainIconText.contains("VIP"))
        #expect(!redacted.spacers[0].customText.contains("Boss"))
        if case .frontmostApp(let bid, let appName) = redacted.triggers[0].condition {
            #expect(!bid.contains("privateapp"))
            #expect(bid.hasPrefix("bundle:hash:"))
            #expect(!appName.contains("Acme"))
        } else {
            Issue.record("Expected frontmostApp trigger condition")
        }
    }

    @Test("BundleIdentityMatcher rejects 3-segment vendor root stripping")
    func bundleIdentityMatcherThreeSegmentGuard() {
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.anyvendor.status") == nil)
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.anyvendor.agent") == nil)
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.anyvendor.menu") == nil)
        #expect(BundleIdentityMatcher.areRelated("com.anyvendor.status", "com.anyvendor.other") == false)
        #expect(BundleIdentityMatcher.areRelated("com.anyvendor", "com.anyvendor.status") == false)
        #expect(BundleIdentityMatcher.parentBundleIdentifier(for: "com.anyvendor.app.status") == "com.anyvendor.app")
        #expect(BundleIdentityMatcher.areRelated("com.anyvendor.app.status", "com.anyvendor.app") == true)
    }

    @Test("MenuBarIdentityReconciler splits #inst suffix without regex and sorts deterministically")
    func multiInstanceSuffixZeroRegex() {
        let split2 = MenuBarIdentityReconciler.splitMultiInstanceSuffix("com.tencent.qq::QQ#inst2")
        #expect(split2?.base == "com.tencent.qq::QQ")
        #expect(split2?.rawOrdinal == 2)
        #expect(MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: "com.tencent.qq::QQ#inst1") == nil)
        #expect(MenuBarIdentityReconciler.instanceOrdinal(fromCanonicalID: "com.tencent.qq::QQ#inst12") == 12)
        #expect(MenuBarIdentityReconciler.splitMultiInstanceSuffix("com.tencent.qq::QQ#inst") == nil)
        #expect(MenuBarIdentityReconciler.splitMultiInstanceSuffix("com.tencent.qq::QQ#slot1") == nil)
        #expect(MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: "com.tencent.qq::QQ#inst3") == "com.tencent.qq::QQ")

        let base = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.qq", itemTitle: "QQ"),
            displayName: "QQ", ownerName: "QQ", bundleIdentifier: "com.tencent.qq",
            pid: 10, windowID: 1, bounds: CodableRect(x: 900, y: 0, width: 24, height: 24), section: .hidden
        )
        let inst2 = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.qq", itemTitle: "QQ#inst2"),
            displayName: "QQ", ownerName: "QQ", bundleIdentifier: "com.tencent.qq",
            pid: 20, windowID: 2, bounds: CodableRect(x: 860, y: 0, width: 24, height: 24), section: .hidden
        )
        let inst3 = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.tencent.qq", itemTitle: "QQ#inst3"),
            displayName: "QQ", ownerName: "QQ", bundleIdentifier: "com.tencent.qq",
            pid: 30, windowID: 3, bounds: CodableRect(x: 820, y: 0, width: 24, height: 24), section: .hidden
        )
        let profile = BarProfile(name: "P", itemOrder: [base.key.canonicalID])
        let sorted = profile.sortItems([inst3, base, inst2])
        #expect(sorted.map(\.key.canonicalID) == [base.key.canonicalID, inst2.key.canonicalID, inst3.key.canonicalID])
    }

    @Test("LayoutClassifier fuzzyScore matches telemetry substring and static Chinese pinyin separately")
    func fuzzyScoreTelemetryAndPinyinSeparation() {
        let item = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.example.net", itemTitle: "网络监控"),
            displayName: "123 KB/s",
            ownerName: "网络助手",
            bundleIdentifier: "com.example.net",
            pid: 99,
            windowID: 5,
            bounds: CodableRect(x: 800, y: 0, width: 48, height: 24),
            section: .alwaysShown,
            axTitle: "123 KB/s",
            axDescription: "下行 456 KB/s"
        )
        #expect(LayoutClassifier.fuzzyScore(query: "wlzs", item: item) >= 340)
        #expect(LayoutClassifier.fuzzyScore(query: "456", item: item) == 480)
        #expect(LayoutClassifier.fuzzyScore(query: "wljk", item: item) >= 340)
    }

    @Test("AgentStatusEntry parses ISO8601 dates with and without fractional seconds via static format styles")
    func agentStatusEntryISO8601Parsing() throws {
        let withFrac = #"{"id":"a1","source":"Codex","title":"Done","updatedAt":"2026-12-26T10:15:30.250Z"}"#
        let e1 = try JSONDecoder().decode(AgentStatusEntry.self, from: Data(withFrac.utf8))
        #expect(e1.id == "a1")
        #expect(abs(e1.updatedAt.timeIntervalSince1970 - 1798280130.25) < 0.01)

        let noFrac = #"{"id":"a2","source":"Claude","title":"Ready","updatedAt":"2026-12-26T10:15:30Z"}"#
        let e2 = try JSONDecoder().decode(AgentStatusEntry.self, from: Data(noFrac.utf8))
        #expect(e2.id == "a2")
        #expect(abs(e2.updatedAt.timeIntervalSince1970 - 1798280130.0) < 0.01)
    }

    @Test("MenuBarLiveActivityClassifier uses screen-relative top band on vertically stacked displays")
    func liveActivityClassifierStackedDisplays() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: 900, width: 1920, height: 1080),
            CGRect(x: 0, y: -1080, width: 1920, height: 1080)
        ]

        // Status items & native `<<` overflow button on lower display (y = 908) and upper display (y = -1072) pass
        #expect(
            MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                role: "AXMenuBarItem",
                subrole: "AXMenuExtra",
                identifier: "ControlCenter.Clock",
                frame: CGRect(x: 1700, y: 908, width: 120, height: 22),
                screenQuartzFrames: screens
            ) == false
        )
        #expect(
            MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                role: "AXButton",
                subrole: "",
                identifier: "MenuBarOverflowButton",
                frame: CGRect(x: 1400, y: -1072, width: 22, height: 24),
                screenQuartzFrames: screens
            ) == false
        )

        // Expanded popovers below the menu bar band on upper (y = -1020) and lower (y = 950) displays are detected and skipped
        #expect(
            MenuBarLiveActivityClassifier.isExpandedLiveActivityOrPopover(
                role: "AXGroup",
                subrole: "",
                identifier: "",
                frame: CGRect(x: 1200, y: -1020, width: 280, height: 160),
                screenQuartzFrames: screens
            ) == true
        )
        #expect(
            MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                role: "AXGroup",
                subrole: "",
                identifier: "",
                frame: CGRect(x: 1200, y: 950, width: 280, height: 180),
                screenQuartzFrames: screens
            ) == true
        )
    }

    @Test("PersistenceStore.saveAsync coalesces rapid writes and flushPendingSavesSync persists latest snapshot")
    func persistenceStoreAsyncCoalesceAndFlush() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DouhuaBarAsyncPersist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let configURL = tempDir.appendingPathComponent("config.v1.json")
        let store = PersistenceStore(fileURL: configURL)

        var first = DouhuaBarSettings.defaultSettings(language: .en)
        first.itemClickCounts = ["com.example.app::App": 1]
        var second = first
        second.itemClickCounts = ["com.example.app::App": 5]
        var final = second
        final.itemClickCounts = ["com.example.app::App": 42]

        store.saveAsync(first)
        store.saveAsync(second)
        try store.flushPendingSavesSync(final)

        let loaded = store.load()
        #expect(loaded.itemClickCounts["com.example.app::App"] == 42)
    }

    @Test("MenuBarTitleSanitizer precompiled regexes classify volatile telemetry accurately")
    func titleSanitizerPrecompiledRegexes() {
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("2") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("99+") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("12.4 KB/s") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("up: 20") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("Backup 3") == false)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("0KB/s\n11KB/s") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("12月5日 12:39") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("42℃ · 1800 RPM") == true)
        #expect(MenuBarTitleSanitizer.isVolatileTelemetryTitle("ClashX Meta") == false)
    }

    @Test("ShortcutKeyCombo maps F1-F20, arrows, navigation, punctuation, and detects per-item hotkey conflicts")
    func fullKeyNamesAndPerItemHotkeyConflicts() {
        #expect(ShortcutKeyCombo.keyName(for: 122) == "F1")
        #expect(ShortcutKeyCombo.keyName(for: 90) == "F20")
        #expect(ShortcutKeyCombo.keyName(for: 123) == "←")
        #expect(ShortcutKeyCombo.keyName(for: 124) == "→")
        #expect(ShortcutKeyCombo.keyName(for: 125) == "↓")
        #expect(ShortcutKeyCombo.keyName(for: 126) == "↑")
        #expect(ShortcutKeyCombo.keyName(for: 51) == "⌫")
        #expect(ShortcutKeyCombo.keyName(for: 117) == "⌦")
        #expect(ShortcutKeyCombo.keyName(for: 116) == "PageUp")
        #expect(ShortcutKeyCombo.keyName(for: 50) == "`")
        #expect(ShortcutKeyCombo.keyName(for: 27) == "-")
        #expect(ShortcutKeyCombo.keyName(for: 82) == "Num 0")
        #expect(!ShortcutKeyCombo.keyName(for: 122).hasPrefix("Key("))

        var settings = DouhuaBarSettings.defaultSettings(language: .en)
        settings.perItemHotkeys["com.example.vpn::VPN"] = settings.commandBarHotkey
        settings.perItemHotkeys["com.example.mail::Mail"] = ShortcutKeyCombo(keyCode: 122, carbonModifiers: 256)
        let conflicts = HotkeyConflictDetector.conflictingIdentifiers(in: settings)
        #expect(conflicts.contains("commandBar"))
        #expect(conflicts.contains("item:com.example.vpn::VPN"))
        #expect(!conflicts.contains("item:com.example.mail::Mail"))
    }

    @Test("AppCompatibilityRegistry.isSystemMenuBarBundle distinguishes system extras from Apple desktop hosts")
    func systemMenuBarBundleClassification() {
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.focus") == true)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.BluetoothUIServer") == true)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.NowPlaying") == true)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("COM.APPLE.CONTROLCENTER") == true)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.Passwords.MenuBarExtra") == true)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.weather.menu") == true)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.Terminal") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.dt.Xcode") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.Safari") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.FinalCut") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.logic10") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.QuickTimePlayerX") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.apple.TestFlight") == false)
        #expect(AppCompatibilityRegistry.isSystemMenuBarBundle("com.tencent.qq") == false)
    }

    @Test("DiagnosticPrivacyRedactor.sanitizedTraceEvent hashes canonicalIDs and changedItems titles by default")
    func diagnosticTraceEventRedaction() {
        let event = DiagnosticTraceEvent(
            seq: 7,
            timestampISO8601: "2026-12-26T12:00:00.000Z",
            uptimeMs: 1200,
            category: .hiding,
            level: .info,
            message: "Auto-reveal at /Users/alice/test",
            metadata: [
                "canonicalID": "com.tencent.xinWeChat::Alice",
                "changedItems": "com.tencent.xinWeChat::Alice (title=3 unread), com.lark::Meeting",
                "engine": "assessmentMode"
            ]
        )

        let redacted = DiagnosticPrivacyRedactor.sanitizedTraceEvent(
            event,
            includeRawMenuTitles: false,
            homePath: "/Users/alice",
            userName: "alice"
        )
        #expect(!redacted.message.contains("/Users/alice"))
        #expect(redacted.message.contains("~"))
        #expect(redacted.metadata["canonicalID"]?.hasPrefix("com.tencent.xinWeChat::hash:") == true)
        #expect(!(redacted.metadata["changedItems"]?.contains("Alice") ?? true))
        #expect(!(redacted.metadata["changedItems"]?.contains("3 unread") ?? true))
        #expect(!(redacted.metadata["changedItems"]?.contains("Meeting") ?? true))
        #expect(redacted.metadata["changedItems"]?.contains("com.tencent.xinWeChat::hash:") == true)
        #expect(redacted.metadata["changedItems"]?.contains("com.lark::hash:") == true)
        #expect(redacted.metadata["engine"] == "assessmentMode")

        let rawAllowed = DiagnosticPrivacyRedactor.sanitizedTraceEvent(
            event,
            includeRawMenuTitles: true,
            homePath: "/Users/alice",
            userName: "alice"
        )
        #expect(!rawAllowed.message.contains("/Users/alice"))
        #expect(rawAllowed.metadata["canonicalID"] == "com.tencent.xinWeChat::Alice")
        #expect(rawAllowed.metadata["changedItems"]?.contains("3 unread") == true)
    }

    @Test("TriggerEvaluator supports Wi-Fi SSID, battery threshold, overnight schedules, and restorationPolicy deactivation")
    func triggerEvaluatorExtendedConditionsAndRollback() {
        let focusID = UUID()
        let wifiTrigger = AutomationTrigger(
            name: "Office Wi-Fi",
            condition: .wifiSSID(ssid: "CorpNet"),
            action: .switchProfile(profileId: focusID),
            restorationPolicy: .restorePrevious
        )
        let lowBatteryTrigger = AutomationTrigger(
            name: "Low Battery",
            condition: .batteryBelow(percent: 25),
            action: .collapseHiddenSection,
            restorationPolicy: .keepApplied
        )
        let nightSchedule = AutomationTrigger(
            name: "Night",
            condition: .timeSchedule(startMinutes: 22 * 60, endMinutes: 7 * 60),
            action: .collapseHiddenSection,
            restorationPolicy: .restorePrevious
        )
        let daySchedule = AutomationTrigger(
            name: "Work Hours",
            condition: .timeSchedule(startMinutes: 9 * 60, endMinutes: 18 * 60),
            action: .revealHiddenSection,
            restorationPolicy: .restorePrevious
        )

        let baseline = SystemContextSnapshot(isOnBattery: false, batteryPercent: 80, currentWiFiSSID: "Home", currentMinuteOfDay: 12 * 60)
        let officeNight = SystemContextSnapshot(isOnBattery: true, batteryPercent: 20, currentWiFiSSID: "corpnet", currentMinuteOfDay: 23 * 60)

        let activated = TriggerEvaluator.newlyActivatedTriggers(
            triggers: [wifiTrigger, lowBatteryTrigger, nightSchedule, daySchedule],
            previous: baseline,
            current: officeNight
        )
        #expect(Set(activated.map(\.name)) == Set(["Office Wi-Fi", "Low Battery", "Night"]))
        #expect(TriggerEvaluator.matches(condition: .timeSchedule(startMinutes: 22 * 60, endMinutes: 7 * 60), context: SystemContextSnapshot(currentMinuteOfDay: 6 * 60 + 59)) == true)
        #expect(TriggerEvaluator.matches(condition: .timeSchedule(startMinutes: 22 * 60, endMinutes: 7 * 60), context: SystemContextSnapshot(currentMinuteOfDay: 7 * 60)) == false)
        #expect(TriggerEvaluator.matches(condition: .batteryBelow(percent: 25), context: SystemContextSnapshot(isOnBattery: false, batteryPercent: 15)) == false)

        // Exiting office + night + low battery only returns triggers with `.restorePrevious`
        let morningHome = SystemContextSnapshot(isOnBattery: false, batteryPercent: 90, currentWiFiSSID: "Home", currentMinuteOfDay: 8 * 60)
        let deactivated = TriggerEvaluator.newlyDeactivatedTriggers(
            triggers: [wifiTrigger, lowBatteryTrigger, nightSchedule, daySchedule],
            previous: officeNight,
            current: morningHome
        )
        #expect(Set(deactivated.map(\.name)) == Set(["Office Wi-Fi", "Night"]))
    }

    @Test("ProcessResponsivenessLedger, CrowdingLaneLedger, and GlyphPixelDiffDetector behave accurately")
    func newRuntimeGuardsAndPixelDiff() {
        var ledger = ProcessResponsivenessLedger(maxFailuresBeforeBackoff: 3, backoffScheduleSeconds: [10, 30, 60])
        let t0 = Date(timeIntervalSinceReferenceDate: 500_000)
        ledger.recordFailure(pid: 42, now: t0)
        ledger.recordFailure(pid: 42, now: t0)
        #expect(ledger.isInBackoff(pid: 42, now: t0) == false)

        ledger.recordFailure(pid: 42, now: t0)
        #expect(ledger.isInBackoff(pid: 42, now: t0.addingTimeInterval(5)) == true)
        #expect(ledger.isInBackoff(pid: 42, now: t0.addingTimeInterval(11)) == false)

        ledger.recordFailure(pid: 42, now: t0.addingTimeInterval(12))
        #expect(ledger.isInBackoff(pid: 42, now: t0.addingTimeInterval(35)) == true)

        ledger.recordSuccess(pid: 42)
        #expect(ledger.failureCount(for: 42) == 0)
        ledger.recordFailure(pid: 99, now: t0)
        ledger.prune(keepingLivePIDs: [42])
        #expect(ledger.failureCount(for: 99) == 0)

        var widthLedger = CrowdingLaneLedger()
        widthLedger.recordWidth(34.2, canonicalID: "a::A", displayKey: "1512-notch")
        widthLedger.recordWidth(48.0, canonicalID: "b::B", displayKey: "1512-notch")
        widthLedger.recordWidth(999.0, canonicalID: "bad::Bad", displayKey: "1512-notch")
        #expect(widthLedger.width(for: "bad::Bad", displayKey: "1512-notch") == nil)
        let total = widthLedger.estimatedTotalWidth(
            for: ["a::A", "b::B", "unknown::U"],
            displayKey: "1512-notch",
            spacing: 6.0,
            defaultItemWidth: 30.0
        )
        #expect(abs(total - (34.0 + 48.0 + 30.0 + 12.0)) < 0.01)

        let base = [UInt8](repeating: 100, count: GlyphPixelDiffDetector.expectedByteCount)
        #expect(GlyphPixelDiffDetector.differencePercent(previousRGBA16x16: base, currentRGBA16x16: base) == 0.0)
        var withBadge = base
        // Flip 16 out of 256 pixels (6.25%) to bright red
        for p in 0..<16 {
            withBadge[p * 4] = 255
            withBadge[p * 4 + 1] = 20
            withBadge[p * 4 + 2] = 20
            withBadge[p * 4 + 3] = 255
        }
        let diff = GlyphPixelDiffDetector.differencePercent(previousRGBA16x16: base, currentRGBA16x16: withBadge)
        #expect(abs(diff - 6.25) < 0.001)
    }

    @Test("New Phase 2/3 settings decode backwards-compatibly, clamp extremes, enforce invariants, and redact privacy fields")
    func phase2And3SettingsDecodeAndRedaction() throws {
        // Legacy JSON missing all new fields
        let legacyJSON = Data(#"{"hidingEngine":"controlCenterNative","useNativeMacOS27Hiding":false}"#.utf8)
        let decoded = try JSONDecoder().decode(DouhuaBarSettings.self, from: legacyJSON)
        #expect(decoded.hidingEngine == .controlCenterNative)
        #expect(decoded.useNativeMacOS27Hiding == true)
        #expect(decoded.emptyMenuBarClickMode == .disabled)
        #expect(decoded.showHiddenItemsOnBigScreen == false)
        #expect(decoded.bigScreenMinWidth == 1920.0)
        #expect(decoded.autoFallbackToFloatingBarOnOverflow == true)
        #expect(decoded.perItemHotkeys.isEmpty)
        #expect(decoded.menuBarStyling.roundTopScreenCorners == false)
        #expect(decoded.showForUpdates.enableVisualBadgeDiff == true)

        // Clamping extreme numeric values
        let extremeJSON = Data("""
        {
          "bigScreenMinWidth": 99999,
          "menuBarStyling": { "screenCornerRadius": 99 },
          "showForUpdates": { "visualDifferenceThresholdPercent": 0.01 },
          "triggers": [
            {
              "name": "Home",
              "condition": { "wifiSSID": { "ssid": "SecretOfficeWiFi" } },
              "action": { "revealHiddenSection": {} }
            },
            {
              "name": "Low",
              "condition": { "batteryBelow": { "percent": 1 } },
              "action": { "collapseHiddenSection": {} }
            }
          ],
          "profiles": [
            {
              "name": "Main",
              "groups": [
                { "name": "Dev", "canonicalIDs": ["com.example.dev::Tool"] }
              ]
            }
          ]
        }
        """.utf8)
        var extreme = try JSONDecoder().decode(DouhuaBarSettings.self, from: extremeJSON)
        #expect(extreme.bigScreenMinWidth == 5120.0)
        #expect(extreme.menuBarStyling.screenCornerRadius == 28.0)
        #expect(extreme.showForUpdates.visualDifferenceThresholdPercent == 0.5)
        #expect(extreme.triggers[0].restorationPolicy == .keepApplied)
        #expect(extreme.profiles[0].groups[0].pinAsMenuBarFolder == false)
        if case .batteryBelow(let pct) = extreme.triggers[1].condition {
            #expect(pct == 5)
        } else {
            Issue.record("Expected batteryBelow condition")
        }

        // Redaction hides perItemHotkeys canonical ID titles and Wi-Fi SSID names
        extreme.perItemHotkeys["com.example.secret::PrivateToken"] = ShortcutKeyCombo(keyCode: 122, carbonModifiers: 256)
        let redacted = DiagnosticPrivacyRedactor.sanitizedSettings(extreme, includeRawMenuTitles: false)
        #expect(redacted.perItemHotkeys["com.example.secret::PrivateToken"] == nil)
        #expect(redacted.perItemHotkeys.keys.first?.hasPrefix("com.example.secret::hash:") == true)
        if case .wifiSSID(let ssid) = redacted.triggers[0].condition {
            #expect(!ssid.contains("SecretOfficeWiFi"))
            #expect(ssid.hasPrefix("<redacted len="))
        } else {
            Issue.record("Expected wifiSSID condition")
        }
    }

    @Test("Right-floating Live Activity capsules do not cause false cascading overflow when space exists left of pills")
    func rightFloatingLiveActivityBarrierPreventsCascadingOverflow() {
        let pillsWithOverlap: [CGRect] = [
            CGRect(x: 1190, y: 0, width: 72, height: 24),
            CGRect(x: 1194, y: 2, width: 64, height: 20), // overlapping child rect must merge
            CGRect(x: 1270, y: 0, width: 82, height: 24)
        ]

        // 1800x1169 notched display: notchRightX = 1010, MainToggle at x = 1360.
        // Effective barrier = 1010 + (72 + 6) + (82 + 6) = 1176 (not 1352).
        let barrier = NativeOverflowPlanner.computeEffectiveLeftBarrierX(
            screenMinX: 0,
            screenMaxX: 1800,
            notchRightX: 1010,
            frontmostAppMenuRightX: 420,
            liveActivityFramesOnScreen: pillsWithOverlap,
            referenceRightX: 1360
        )
        #expect(barrier == 1176.0)

        let mainToggle = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.douhuabar.app", itemTitle: "DouhuaBar.MainToggle"),
            displayName: "Douhua Bar",
            ownerName: "Douhua Bar",
            bundleIdentifier: "com.douhuabar.app",
            pid: 99,
            windowID: 0,
            bounds: CodableRect(x: 1360, y: 0, width: 32, height: 24),
            section: .alwaysShown,
            isSystemItem: true
        )
        let defender = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.microsoft.wdav.tray", itemTitle: "Defender"),
            displayName: "Defender",
            ownerName: "Defender",
            bundleIdentifier: "com.microsoft.wdav.tray",
            pid: 201,
            windowID: 21,
            bounds: CodableRect(x: 1400, y: 0, width: 32, height: 24),
            section: .alwaysShown
        )
        let clashX = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.metacubex.ClashX.meta", itemTitle: "ClashX"),
            displayName: "ClashX",
            ownerName: "ClashX",
            bundleIdentifier: "com.metacubex.ClashX.meta",
            pid: 202,
            windowID: 22,
            bounds: CodableRect(x: 1440, y: 0, width: 52, height: 24),
            section: .alwaysShown
        )

        // With 184pt free (1360 - 1176), no items should be overflow-hidden.
        let freshOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [mainToggle, defender, clashX],
            allItems: [mainToggle, defender, clashX],
            sawSystemOverflowIndicator: false,
            leftBarrierX: barrier,
            screenMaxX: 1800,
            existingOverflowBundles: [],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(["com.douhuabar.app"])
        )
        #expect(freshOverflow.isEmpty)

        // Even after pills slide right to hug x = 1460, the barrier stays invariant at 1176.0.
        let shiftedPills: [CGRect] = [
            CGRect(x: 1290, y: 0, width: 72, height: 24),
            CGRect(x: 1370, y: 0, width: 82, height: 24)
        ]
        let shiftedBarrier = NativeOverflowPlanner.computeEffectiveLeftBarrierX(
            screenMinX: 0,
            screenMaxX: 1800,
            notchRightX: 1010,
            frontmostAppMenuRightX: 420,
            liveActivityFramesOnScreen: shiftedPills,
            referenceRightX: 1460
        )
        #expect(shiftedBarrier == 1176.0)

        // Previously false-overflowed items restore cleanly when 184pt is free.
        let restored = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [mainToggle],
            allItems: [mainToggle, defender, clashX],
            sawSystemOverflowIndicator: false,
            leftBarrierX: barrier,
            screenMaxX: 1800,
            existingOverflowBundles: ["com.microsoft.wdav.tray", "com.metacubex.ClashX.meta"],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(["com.douhuabar.app"])
        )
        #expect(restored.isEmpty)

        // Genuinely crowded bar (pills pushed right against the notch, leftmost item at x=1180 -> 4pt left)
        // must still trigger overflow concealing.
        let crowdedPills: [CGRect] = [
            CGRect(x: 1012, y: 0, width: 72, height: 24),
            CGRect(x: 1090, y: 0, width: 82, height: 24)
        ]
        let crowdedBarrier = NativeOverflowPlanner.computeEffectiveLeftBarrierX(
            screenMinX: 0,
            screenMaxX: 1800,
            notchRightX: 1010,
            frontmostAppMenuRightX: 420,
            liveActivityFramesOnScreen: crowdedPills,
            referenceRightX: 1180
        )
        #expect(crowdedBarrier == 1176.0)
        let crowdedItem = MenuBarItemSnapshot(
            key: MenuBarItemKey(bundleIdentifier: "com.microsoft.wdav.tray", itemTitle: "Defender"),
            displayName: "Defender",
            ownerName: "Defender",
            bundleIdentifier: "com.microsoft.wdav.tray",
            pid: 201,
            windowID: 21,
            bounds: CodableRect(x: 1180, y: 0, width: 32, height: 24),
            section: .alwaysShown
        )
        let crowdedOverflow = NativeOverflowPlanner.computeAutomaticOverflowBundles(
            visibleItems: [crowdedItem, clashX],
            allItems: [crowdedItem, clashX],
            sawSystemOverflowIndicator: false,
            leftBarrierX: crowdedBarrier,
            screenMaxX: 1800,
            existingOverflowBundles: [],
            protectedBundleIDs: NativeHidingPlanner.protectedBundleIDs.union(["com.douhuabar.app"])
        )
        #expect(crowdedOverflow.contains("com.microsoft.wdav.tray"))
    }
}
