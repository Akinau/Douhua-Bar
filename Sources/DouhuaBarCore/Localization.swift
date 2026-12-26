import Foundation

/// Type-safe trilingual localization helper for Douhua Bar (Simplified Chinese, Japanese, English).
public struct L10n: Sendable, Equatable {
    public let code: String

    public init(language: AppLanguage, preferredLanguages: [String] = Locale.preferredLanguages) {
        self.code = language.resolvedLanguageCode(preferredLanguages: preferredLanguages)
    }

    public init(code: String) {
        self.code = code
    }

    private func pick(_ zh: String, _ ja: String, _ en: String) -> String {
        switch code {
        case "ja": return ja
        case "en": return en
        default: return zh
        }
    }

    // MARK: - App Identity
    public var appName: String { "Douhua Bar" }
    public var tagline: String {
        pick("掌控您的 macOS 菜单栏。", "メニューバーを美しく整理。", "Take control of your macOS menu bar.")
    }

    // MARK: - Sections & Enum Titles
    public func sectionTitle(_ section: MenuBarSection) -> String {
        switch section {
        case .alwaysShown: return pick("显示的项目", "表示中の項目", "Shown Items")
        case .hidden: return pick("隐藏项目", "非表示の項目", "Hidden Items")
        case .alwaysHidden: return pick("始终隐藏", "常に非表示", "Always Hidden")
        }
    }

    public func sectionSubtitle(_ section: MenuBarSection) -> String {
        switch section {
        case .alwaysShown: return pick("始终显示在顶部状态栏右侧", "メニューバー右側に常時表示", "Always visible in the menu bar")
        case .hidden: return pick("默认收起，点击、悬停或打开 Douhua 栏时展示", "クリック・ホバー・Douhuaバーで展開", "Hidden until clicked, hovered, or opened in Douhua Bar")
        case .alwaysHidden: return pick("彻底收纳，仅在全局搜索或全展开时访问", "常に隠し、検索や全展開時のみ操作", "Always concealed unless Show All or searched")
        }
    }

    public func layoutModeTitle(_ mode: LayoutMode) -> String {
        switch mode {
        case .onDemand: return pick("按需整理 (On-Demand)", "オンデマンド (On-Demand)", "On-Demand")
        case .live: return pick("实时整理 (Live)", "リアルタイム (Live)", "Live")
        }
    }

    public func layoutModeSubtitle(_ mode: LayoutMode) -> String {
        switch mode {
        case .onDemand: return pick("完全由你掌控，仅在你点击整理或拖放时移动图标", "あなたの操作時のみアイコンを移動（推奨）", "Only moves items when you click organize or drag")
        case .live: return pick("应用启停或切换预设时自动维护菜单栏顺序", "アプリ増減やプロファイル切替時に自動で再配置", "Automatically keeps items sorted as apps open or switch")
        }
    }

    public func spacerStyleTitle(_ style: SpacerStyle) -> String {
        switch style {
        case .blank: return pick("透明空白", "空白スペース", "Blank Space")
        case .verticalLine: return pick("细竖线 │", "縦ライン │", "Vertical Line │")
        case .dot: return pick("极简圆点 •", "ドット •", "Minimal Dot •")
        case .pill: return pick("胶囊分隔", "ピル区切り", "Pill Divider")
        case .customText: return pick("自定义字符", "カスタム文字", "Custom Text")
        }
    }

    public func mainIconStyleTitle(_ style: MainIconStyle) -> String {
        switch style {
        case .ellipsis: return pick("••• 省略号", "••• リーダー", "••• Ellipsis")
        case .douhuaBowl: return pick("🥣 豆花碗徽标", "🥣 Douhua ボウル", "🥣 Douhua Bowl")
        case .sliders: return pick("控制滑块", "スライダー", "Sliders")
        case .chevron: return pick("折叠箭头", "シェブロン", "Chevron")
        case .waveform: return pick("律动竖条", "バー波形", "Bars")
        case .bento: return pick("九宫格", "グリッド", "Grid")
        case .custom: return pick("自定义文字", "カスタム文字", "Custom Text")
        }
    }

    public func floatingBarThemeTitle(_ theme: FloatingBarTheme) -> String {
        switch theme {
        case .liquidGlassRegular: return pick("macOS 27 液态玻璃 · 标准", "Liquid Glass・標準", "Liquid Glass · Regular")
        case .liquidGlassClear: return pick("macOS 27 液态玻璃 · 通透", "Liquid Glass・クリア", "Liquid Glass · Clear")
        case .frostedDark: return pick("深色磨砂玻璃", "ダークフロスト", "Frosted Dark")
        case .frostedLight: return pick("浅色磨砂玻璃", "ライトフロスト", "Frosted Light")
        case .tintedAccent: return pick("自定义染色玻璃", "ティントガラス", "Tinted Glass")
        }
    }

    public func primaryClickActionTitle(_ action: PrimaryClickAction) -> String {
        switch action {
        case .floatingBar: return pick("弹出 Douhua 悬浮玻璃栏", "Douhua フローティングバーを開く", "Open Douhua Floating Bar")
        case .inlineExpand: return pick("在顶部菜单栏原位展开", "メニューバー内で直接展開", "Expand Inline in Menu Bar")
        case .commandBar: return pick("打开 Command Bar 搜索", "Command Bar 検索を開く", "Open Command Bar Search")
        }
    }

    public func menuBarPillStyleTitle(_ style: MenuBarPillStyle) -> String {
        switch style {
        case .none: return pick("标准系统样式", "標準メニューバー", "Standard")
        case .fullBarTint: return pick("状态栏整体圆角染色", "メニューバー全体ティント", "Full Bar Tint")
        case .separatePills: return pick("分段液态胶囊 (Separate Pills)", "セパレートピル", "Separate Pills")
        }
    }

    public func triggerConditionSummary(_ condition: TriggerCondition) -> String {
        switch condition {
        case .batteryPower: return pick("使用电池供电时", "バッテリー駆動時", "On Battery Power")
        case .acPower: return pick("接通电源适配器时", "電源アダプタ接続時", "On AC Power")
        case .darkMode: return pick("系统切换为深色模式时", "ダークモード時", "In Dark Mode")
        case .lightMode: return pick("系统切换为浅色模式时", "ライトモード時", "In Light Mode")
        case .builtInDisplayOnly: return pick("仅使用内建屏幕时", "内蔵ディスプレイのみの時", "Built-in Display Only")
        case .externalDisplayConnected: return pick("连接外接显示器时", "外部ディスプレイ接続時", "External Display Connected")
        case .microphoneActive: return pick("麦克风占用录音时", "マイク使用中", "When Microphone is Active")
        case .screenSharingActive: return pick("会议 / 演示软件前台或系统录屏时", "会議 / プレゼンアプリ最前面または画面収録中", "Conferencing / Keynote Frontmost or Screen Capture")
        case .frontmostApp(_, let name): return pick("打开 \(name) 时", "\(name) が最前面の時", "When \(name) is Frontmost")
        case .wifiSSID(let ssid): return pick("连接 Wi-Fi「\(ssid)」时", "Wi-Fi「\(ssid)」接続時", "When on Wi-Fi “\(ssid)”")
        case .batteryBelow(let pct): return pick("电池电量低于 \(pct)% 时", "バッテリー残量 \(pct)% 未満時", "When Battery ≤ \(pct)%")
        case .timeSchedule(let start, let end):
            let s = String(format: "%02d:%02d", start / 60, start % 60)
            let e = String(format: "%02d:%02d", end / 60, end % 60)
            return pick("每日 \(s)–\(e)", "毎日 \(s)–\(e)", "Daily \(s)–\(e)")
        }
    }

    public func triggerActionSummary(_ action: TriggerAction) -> String {
        switch action {
        case .switchProfile: return pick("切换配置预设", "プロファイル切替", "Switch Profile")
        case .revealHiddenSection: return pick("自动展开隐藏项目", "非表示エリアを展開", "Reveal Hidden Items")
        case .collapseHiddenSection: return pick("自动收起隐藏项目", "非表示エリアを収納", "Collapse Hidden Items")
        case .openFloatingBar: return pick("弹出 Douhua 栏", "Douhua バーを表示", "Show Douhua Bar")
        }
    }

    // MARK: - Sidebar Tabs (Bartender 7 Inspired Structure)
    public var settingsWindowTitle: String { "Douhua Bar" }
    public var searchSidebarPlaceholder: String { pick("搜索设置…", "設定を検索…", "Search settings…") }
    public var tabGeneral: String { pick("通用", "一般", "General") }
    public var tabMenuBar: String { pick("菜单栏", "メニューバー", "Menu Bar") }
    public var tabDouhuaBar: String { pick("Douhua 栏", "Douhua バー", "Douhua Bar") }
    public var tabStyling: String { pick("样式", "スタイル", "Styling") }
    public var tabAutomation: String { pick("自动化", "自動化", "Automation") }
    public var tabHotkeys: String { pick("热键", "ホットキー", "Hotkeys") }
    public var tabHygiene: String { pick("进程管家", "プロセス省電力", "Process Hygiene") }
    public var tabToppings: String { pick("豆花小料铺 (Beta)", "トッピング拡張 (Beta)", "Douhua Toppings (Beta)") }
    public var tabPrivacy: String { pick("权限与恢复", "権限と復元", "Permissions & Recovery") }

    // MARK: - General Tab
    public var generalSubtitle: String { pick("配置 Douhua Bar 的基本设置、开机自启与权限。", "基本設定、自動起動、権限を管理します。", "Configure startup, menu bar behavior, and permissions.") }
    public var appSectionHeader: String { pick("应用程序", "アプリケーション", "Application") }
    public var launchAtLoginTitle: String { pick("登录时启动（开机自启）", "ログイン時に起動", "Launch at Login") }
    public var hideDouhuaIconTitle: String { pick("隐藏 Douhua Bar 菜单栏图标", "Douhua Bar アイコンを隠す", "Hide Douhua Bar Menu Icon") }
    public var hideDouhuaIconHint: String { pick("隐藏后可通过快捷键或悬浮触发打开控制。", "非表示中はショートカット等で呼び出せます。", "Use hotkeys or hover triggers while icon is hidden.") }
    public var mainIconLabel: String { pick("菜单栏图标", "メニューバーアイコン", "Menu Bar Icon") }
    public var layoutModeLabel: String { pick("整理策略模式", "レイアウトモード", "Layout Mode") }
    public var relaunchOnboardingBtn: String { pick("重新打开引导向导", "セットアップガイドを開く", "Open Welcome Wizard") }

    // MARK: - Live Menu Bar Preview & Organizer
    public var menuBarTabSubtitle: String { pick("实时预览你的菜单栏，在各分区之间直接拖拽整理项目。", "メニューバーをリアルタイムプレビューし、ドラッグで整理します。", "Live preview of your menu bar — drag items across sections to organize.") }
    public var liveMenuBarPreviewTitle: String { pick("菜单栏实时效果预览 (Live Menu Bar Preview)", "メニューバー ライブプレビュー", "Live Menu Bar Preview") }
    public var recapturePreviewsBtn: String { pick("重新捕获预览", "プレビュー再取得", "Recapture Previews") }
    public var newItemsMarkerText: String { pick("新项目放此处", "新規項目ここ", "New Items Here") }
    public var spacersPaletteTitle: String { pick("间隔调色板", "スペーサーパレット", "Spacer Palette") }
    public var addSpacerBtn: String { pick("新增间隔", "スペーサー追加", "Add Spacer") }
    public var dragToAddSpacerHint: String { pick("点击新增间隔或拖动调整状态栏分组", "クリックで追加・ドラッグでグループ分け", "Add spacers to visually group menu bar items") }
    public var overflowItemsTitle: String { pick("溢出项目", "オーバーフロー項目", "Overflow Items") }
    public var overflowItemsHint: String { pick("空间不足时自动防溢出收纳的项目", "幅が足りない時に自動で隠れる項目", "Items temporarily tucked away when menu bar space runs tight") }
    public var disabledItemsTitle: String { pick("已停用项目", "無効化されたシステム項目", "Disabled System Items") }
    public var disabledItemsHint: String { pick("这些项目已在 macOS 系统设置中隐藏，Douhua Bar 无法控制；可点击前往开启。", "システム設定で非表示に設定されています。クリックで設定を開けます。", "Hidden in macOS System Settings. Open System Settings to re-enable them.") }
    public var openSystemMenuBarSettingsBtn: String { pick("打开系统控制中心设置", "システム設定を開く", "Open Control Center Settings") }
    public var spacingTitle: String { pick("菜单栏项目间距", "メニューバー項目の間隔", "Menu Bar Item Spacing") }
    public var spacingHint: String { pick("修改 macOS 系统全局状态栏间距（重新登录后生效；退出或卸载本应用后仍会保留，卸载前请先切回「系统默认」）。", "macOS 全体のメニューバー間隔を変更します（再ログイン後に反映。アンインストール前に「システム標準」へ戻してください）。", "Modifies the global macOS menu bar spacing (re-login to apply; persists after quitting—reset to System Default before uninstalling).") }
    public var launchAtLoginApprovalBanner: String { pick("请在「系统设置 → 通用 → 登录项」中允许 Douhua Bar 开机启动", "「システム設定 → 一般 → ログイン項目」で Douhua Bar を許可してください", "Please allow Douhua Bar under System Settings → General → Login Items") }
    public var urlActionFocus: String { pick("切换豆花专注模式", "フォーカスモード切替", "Toggle Douhua Focus Mode") }
    public var urlActionNotify: String { pick("显示外部通知胶囊", "外部通知カプセルを表示", "Show External Notification") }
    public var toppingsIslandEmptyHint: String { pick("暂无内容 · 拖入文件或启用 AI Live Hub 后会显示在这里", "項目なし · ファイルのドロップや AI Live Hub 有効化でここに表示されます", "Nothing here yet · Drop files or enable AI Live Hub to see activity") }
    public var fileDropBowlSource: String { pick("暂存豆花碗", "ドロップボウル", "Drop Bowl") }
    public func fileStagedSingle(_ name: String) -> String { pick("已暂存 \(name)", "\(name) を一時保管しました", "Staged \(name)") }
    public func fileStagedCount(_ count: Int) -> String { pick("已暂存 \(count) 个文件", "\(count) 個のファイルを一時保管しました", "Staged \(count) files") }
    public var testAgentNoticeTitle: String { pick("AI Agent 任务完成 · 等待确认", "AI Agent タスク完了 · 確認待ち", "AI Agent task finished · awaiting review") }
    public func devServerStartedTitle(_ port: Int, _ proc: String) -> String { pick(":\(port) \(proc) 已启动", ":\(port) \(proc) が起動しました", ":\(port) \(proc) started") }
    public func cliAgentSessionStartedTitle(_ source: String) -> String { pick("\(source) 会话已启动", "\(source) セッション開始", "\(source) session started") }
    public func cliAgentSessionFinishedTitle(_ source: String) -> String { pick("\(source) 任务已结束 · 请查看终端", "\(source) タスク終了 · ターミナルを確認してください", "\(source) task ended · check terminal") }
    public func buildTaskFinishedTitle(_ label: String, _ seconds: Int) -> String { pick("\(label) 构建/任务已完成 (\(seconds)s)", "\(label) ビルド完了 (\(seconds)s)", "\(label) build finished (\(seconds)s)") }
    public var menuBarPlistAccessTitle: String { pick("菜单栏访问权限 (MenuBar.plist)", "メニューバーアクセス (MenuBar.plist)", "Menu Bar Access (MenuBar.plist)") }
    public var menuBarPlistAccessDesc: String {
        pick(
            "必需（macOS 27）：读取与更新系统 com.apple.MenuBar.plist，以便无需移动鼠标即可管理菜单栏顺序并识别隐藏状态。",
            "推奨（macOS 27）：com.apple.MenuBar.plist を参照・更新し、マウスなしでメニューバーの配置を管理します。",
            "Recommended for macOS 27: Reads & updates com.apple.MenuBar.plist to arrange items without moving your mouse."
        )
    }
    public var grantPlistBookmarkBtn: String { pick("授予访问权限", "アクセス権を付与", "Grant File Access") }
    public var menuBarPlistPanelMessage: String {
        pick(
            "选择“授予访问权限”以启用无需鼠标的菜单栏管理。",
            "「アクセス権を付与」を選択してマウスなしのメニューバー管理を有効にします。",
            "Click \"Grant File Access\" to enable mouse-free menu bar management."
        )
    }
    public var menuBarPlistPanelAccessory: String {
        pick(
            "此权限允许 Douhua Bar 读取和更新此文件（~/Library/Group Containers/com.apple.MenuBar/.../com.apple.MenuBar.plist），以便在 macOS 27 上无需鼠标即可管理菜单栏，不会授予其他文件的访问权限。",
            "この権限により macOS 27 上で com.apple.MenuBar.plist のみを読み書きできます。他のファイルへのアクセスは許可されません。",
            "This grants Douhua Bar access only to com.apple.MenuBar.plist for menu bar management on macOS 27. No other files are accessible."
        )
    }
    public var controlCenterPlistAccessTitle: String {
        pick(
            "控制中心可见性权限 (group.com.apple.controlcenter.plist)",
            "コントロールセンター表示権限 (group.com.apple.controlcenter.plist)",
            "Control Center Visibility Access (group.com.apple.controlcenter.plist)"
        )
    }
    public var controlCenterPlistAccessDesc: String {
        pick(
            "推荐（macOS 27）：允许 Douhua Bar 仅读写此文件以精准逐项隐藏第三方应用，彻底保留原生专注模式（勿扰/睡眠/工作等）与时钟通知中心，不会访问其他文件。",
            "推奨（macOS 27）：このファイルのみを読み書きし、集中モードアイコンや時計を一切隠さずに指定アプリだけを個別に非表示にします。",
            "Recommended (macOS 27): Lets Douhua Bar hide chosen third-party apps individually while keeping Focus Mode (DND/Sleep/Work) and Clock Notification Center 100% native."
        )
    }
    public var controlCenterPlistPanelMessage: String {
        pick(
            "请选择已高亮选中的 group.com.apple.controlcenter.plist 文件，然后点击「授予访问权限」。",
            "選択されている group.com.apple.controlcenter.plist を選んで「アクセス権を付与」をクリックしてください。",
            "Select the highlighted group.com.apple.controlcenter.plist file and click \"Grant File Access\"."
        )
    }
    public var controlCenterPlistPanelAccessory: String {
        pick(
            "此权限仅用于更新 ~/Library/Group Containers/group.com.apple.controlcenter/.../group.com.apple.controlcenter.plist 中的第三方菜单栏显示开关，不会授予其他文件的访问权限。",
            "この権限は group.com.apple.controlcenter.plist 内のメニューバー表示設定の更新にのみ使用され、他のファイルへはアクセスしません。",
            "This permission only allows updating per-app menu bar visibility in group.com.apple.controlcenter.plist. No other files are accessible."
        )
    }
    public func controlCenterUnmatchedHint(_ bundles: [String]) -> String {
        let joined = bundles.joined(separator: ", ")
        return pick(
            "以下应用尚未出现在系统的 TrackedApplications 列表中（请先在「系统设置 → 菜单栏」中显示过一次或改用系统白名单/经典模式）：\(joined)",
            "以下のアプリはまだシステムの TrackedApplications に未登録です: \(joined)",
            "Not yet listed in macOS TrackedApplications (toggle once in System Settings → Menu Bar): \(joined)"
        )
    }

    public func spacingPresetTitle(_ preset: MenuBarSpacingPreset) -> String {
        switch preset {
        case .systemDefault: return pick("系统默认间距", "システム標準", "System Default")
        case .spacious: return pick("宽松 (14px)", "広め (14px)", "Spacious (14px)")
        case .compact: return pick("紧凑 (6px · 推荐)", "コンパクト (6px)", "Compact (6px)")
        case .tight: return pick("极窄 (2px)", "極小 (2px)", "Tight (2px)")
        }
    }

    public func disabledSystemModuleTitle(_ key: String) -> String {
        switch key {
        case "Bluetooth": return pick("蓝牙", "Bluetooth", "Bluetooth")
        case "WiFi", "AirPort": return "Wi-Fi"
        case "Battery": return pick("电池", "バッテリー", "Battery")
        case "Sound": return pick("声音", "サウンド", "Sound")
        case "FocusModes", "DoNotDisturb": return pick("专注模式", "集中モード", "Focus")
        case "ScreenMirroring": return pick("屏幕镜像", "画面ミラーリング", "Screen Mirroring")
        case "KeyboardBrightness": return pick("键盘亮度", "キーボード輝度", "Keyboard Brightness")
        case "StageManager": return pick("台前调度", "ステージマネージャ", "Stage Manager")
        case "UserSwitcher": return pick("快速用户切换", "ユーザ切り替え", "Fast User Switching")
        case "FaceTime": return "FaceTime"
        case "Shortcuts": return pick("快捷指令", "ショートカット", "Shortcuts")
        case "NowPlaying": return pick("正在播放", "再生中", "Now Playing")
        case "Display": return pick("显示器", "ディスプレイ", "Display")
        case "AccessibilityShortcuts": return pick("辅助功能", "アクセシビリティ", "Accessibility")
        case "Clock": return pick("时钟", "時計", "Clock")
        default: return key
        }
    }
    public var smartOrganizeBtn: String { pick("智能推荐整理", "スマート整理", "Smart Auto-Organize") }
    public var refreshBtn: String { pick("刷新", "更新", "Refresh") }
    public var modeCollapsed: String { pick("收起隐藏", "収納中", "Collapsed") }
    public var modeExpanded: String { pick("展开隐藏", "展開中", "Expanded") }
    public var modeShowAll: String { pick("全展开整理", "全展開", "Show All") }
    public var focusModeBadge: String { pick("专注模式", "集中モード", "Focus Mode") }
    public var overflowBadge: String { pick("防溢出已收起", "オーバーフロー保護中", "Overflow Protected") }
    public var filterPlaceholder: String { pick("过滤菜单栏项目…", "項目を検索…", "Filter items…") }
    public var dropHereHint: String { pick("将项目拖放到此处", "ここに項目をドラッグ", "Drag items here") }
    public var triggerMenuAction: String { pick("触发菜单", "メニューを開く", "Activate Item") }
    public var triggerRightClickAction: String { pick("发送右键点击", "右クリックを送信", "Send Right-Click") }
    public var floatingBarClickHint: String { pick("左键/右键直达应用 · ⌥/⌘/⌃+右键整理分组", "左/右クリックでアプリ操作・⌥/⌘/⌃+右クリックで整理", "Left/Right-Click app · ⌥/⌘/⌃+Right-Click to organize") }
    public var menuHidingEngineSubmenu: String { pick("隐藏引擎模式", "非表示エンジン", "Hiding Engine") }
    public var hidingEngineControlCenterOption: String { pick("精准逐项隐藏（推荐 · 专注模式原生）", "個別非表示（推奨・集中モード標準表示）", "Per-App Control Center Hiding (Recommended · Native Focus)") }
    public var hidingEngineAssessmentOption: String { pick("系统白名单模式（免文件授权）", "システム許可リスト（ファイル許可不要）", "Assessment Allowlist Mode (No File Prompt)") }
    public var hidingEngineNativeOption: String { pick("macOS 27 原生引擎（推荐 · 无 << 溢出，系统限制会隐藏勿扰图标）", "macOS 27 ネイティブ（<< なし・集中モードアイコン非表示）", "macOS 27 Native (No << · OS hides Focus icon)") }
    public var hidingEngineClassicOption: String { pick("经典分隔符模式", "クラシック仕切りモード", "Classic Spacer Mode") }
    public var hidingEngineSectionTitle: String { pick("隐藏引擎 (macOS 27)", "非表示エンジン (macOS 27)", "Hiding Engine (macOS 27)") }
    public var hidingEngineControlCenterDesc: String {
        pick(
            "运行时临时关闭指定第三方应用的系统状态栏开关（退出或切换模式时自动恢复全部图标），完全不干涉专注模式（勿扰/睡眠/工作等原图标原生显示）与时钟通知中心；首次启用需授权 group.com.apple.controlcenter.plist。",
            "実行中のみ指定アプリのシステム設定「メニューバーで許可」を一時的に切り替え（終了・切替時に自動復元）、集中モード（おやすみ・睡眠・仕事などの本来のアイコン）や時計・通知センターには干渉しません。",
            "Temporarily toggles macOS Control Center's per-app menu bar switches while running (automatically restoring every app on quit), leaving Focus Mode (all custom icons), Clock, and unhidden items 100% native."
        )
    }
    public var hidingEngineAssessmentDesc: String {
        pick(
            "使用 macOS 27 Assessment Mode 隐藏，完全不修改系统设置中的菜单栏开关、强杀也能自动恢复；但受 Apple 系统限制会接管专注模式图标（通过镜像按钮显示）。",
            "ファイル許可不要の Assessment Mode を使用し、システム設定を一切変更せず強制終了時も自動復元されます（OS の仕様上、集中モードはミラー表示になります）。",
            "Uses macOS 27 Assessment Mode allowlists with zero changes to System Settings › Menu Bar (auto-restores even on force-quit); due to Apple's OS limit, Focus Mode is displayed via Douhua Mirror."
        )
    }
    public var hidingEngineClassicDesc: String {
        pick(
            "使用隐形分隔符收起图标，不干涉任何系统图标；在窄屏/刘海屏可能出现系统 << 箭头。",
            "従来の仕切りでアイコンを隠します。システムアイコンには干渉しませんが、ノッチ付近で << が表示されることがあります。",
            "Uses a classic invisible spacer without touching system icons; may trigger macOS's << overflow chevron on notched displays."
        )
    }
    public func controlCenterHidingActiveStatus(_ count: Int) -> String {
        pick("精准逐项隐藏运行中 · 已隐藏 \(count) 个应用 · 专注模式原生显示", "個別非表示稼働中・\(count) 件非表示・集中モード標準", "Active · Hiding \(count) app(s) · Focus Native")
    }
    public var controlCenterNeedsAccessStatus: String {
        pick("尚未授权 group.com.apple.controlcenter.plist（点击右侧按钮一键授权）", "group.com.apple.controlcenter.plist 未許可", "Needs group.com.apple.controlcenter.plist access")
    }
    public var controlCenterUpgradeBannerTitle: String {
        pick(
            "切换至「精准逐项隐藏」即可 100% 原生保留勿扰/睡眠/工作等所有专注模式图标，且不干涉未隐藏项目",
            "「個別非表示」に切り替えると、すべての集中モードアイコンをシステム標準のまま表示できます",
            "Switch to Per-App Control Center Hiding to keep all Focus Mode icons & unhidden apps 100% macOS native"
        )
    }
    public var controlCenterUpgradeBannerBtn: String { pick("一键授权并切换", "許可して切替", "Grant & Switch") }
    public var focusMirrorTooltip: String { pick("勿扰 / 专注模式已开启（点击临时解锁以管理）", "集中モードがオン（クリックで管理）", "Focus Mode active (Click to manage)") }
    public var moveLeftInSection: String { pick("向左移动一位", "左へ移動", "Move Left") }
    public var moveRightInSection: String { pick("向右移动一位", "右へ移動", "Move Right") }
    public func moveToSection(_ section: MenuBarSection) -> String {
        pick("移至「\(sectionTitle(section))」", "「\(sectionTitle(section))」へ移動", "Move to \(sectionTitle(section))")
    }

    // MARK: - Douhua Bar Tab (Floating Glass Bar)
    public var douhuaBarSubtitle: String { pick("在菜单栏下方以 macOS 27 液态玻璃浮窗呈现隐藏图标，适配刘海屏。", "Liquid Glass のフローティングバーで隠し項目をスマートに表示。", "Show hidden icons in a Liquid Glass bar beneath the menu bar — great for notched Macs.") }
    public var floatingBarLivePreviewTitle: String { pick("Douhua 栏实时预览", "Douhua バー ライブプレビュー", "Douhua Bar Live Preview") }
    public var previewFloatingBarBtn: String { pick("在顶部弹出预览", "実際に表示する", "Show Live Bar") }
    public var glassStyleLabel: String { pick("玻璃材质风格", "ガラススタイル", "Glass Material") }
    public var tintColorLabel: String { pick("染色色调", "ティントカラー", "Tint Color") }
    public var cornerRadiusLabel: String { pick("圆角半径", "角丸半径", "Corner Radius") }
    public var iconSizeLabel: String { pick("图标尺寸", "アイコンサイズ", "Icon Size") }

    // MARK: - Styling Tab
    public var stylingSubtitle: String { pick("使用颜色、圆角和分段液态胶囊自定义顶部菜单栏外观。", "カラーやセパレートピルでメニューバーの外観をカスタマイズ。", "Customize your top menu bar with tints, borders, and Separate Pills.") }
    public var stylingPreviewTitle: String { pick("顶部菜单栏样式预览", "メニューバースタイル プレビュー", "Menu Bar Styling Preview") }
    public var menuBarStylingToggle: String { pick("启用顶部状态栏视觉美化", "メニューバー装飾を有効化", "Enable Menu Bar Styling") }
    public var menuBarStylingBorder: String { pick("显示高光玻璃描边", "ガラスハイライト境界線を表示", "Show Glass Border Highlight") }
    public var menuBarStylingOpacity: String { pick("背景浓度", "不透明度", "Opacity") }

    // MARK: - Status Menu Bar Context Menu & Tooltips
    public var mainButtonTooltip: String {
        pick(
            "Douhua Bar：左键触发，⌥+左键全展开整理，右键打开菜单",
            "Douhua Bar：クリックで切替、⌥+クリックで全展開、右クリックでメニュー",
            "Douhua Bar: Click to toggle, ⌥+Click for Show All, Right-click for menu"
        )
    }
    public var hiddenDividerTooltip: String {
        pick("隐藏区分隔符：按住 ⌘ 拖动到想隐藏图标的右侧", "非表示区切り：⌘ドラッグで境界を調整", "Hidden Divider: Hold ⌘ and drag")
    }
    public var alwaysHiddenDividerTooltip: String {
        pick("永久隐藏分隔符：按住 ⌘ 拖动可划分始终隐藏区", "常に非表示区切り：⌘ドラッグで境界を調整", "Always-Hidden Divider: Hold ⌘ and drag")
    }
    public var menuRevealHidden: String { pick("展开隐藏项目", "非表示項目を展開", "Reveal Hidden") }
    public var menuCollapseHidden: String { pick("收起隐藏项目", "非表示項目を収納", "Collapse Hidden") }
    public var menuOpenFloatingBar: String { pick("打开 Douhua 悬浮栏", "Douhua バーを開く", "Open Douhua Bar") }
    public var menuOpenCommandBar: String { pick("打开 Command Bar 搜索", "Command Bar 検索を開く", "Open Command Bar") }
    public var menuFocusModeOn: String { pick("开启专注模式（极简隐藏）", "集中モードをオン", "Enable Focus Mode") }
    public var menuFocusModeOff: String { pick("退出专注模式", "集中モードを終了", "Exit Focus Mode") }
    public var menuShowAllOn: String { pick("全部展开以便 ⌘ 拖拽整理", "⌘ドラッグ整理のため全展開", "Show All for ⌘-Dragging") }
    public var menuShowAllOff: String { pick("退出全展开整理模式", "全展開モードを終了", "Exit Show All Mode") }
    public var menuSwitchProfile: String { pick("切换配置预设", "プロファイル切替", "Switch Profile") }
    public var menuSwitchLanguage: String { pick("界面语言 (Language)", "表示言語 (Language)", "Language") }
    public var menuOpenSettings: String { pick("整理菜单栏与偏好设置…", "設定・ライブプレビュー…", "Settings & Preview…") }
    public var menuOpenPermissionHUD: String { pick("权限悬浮拖拽引导窗…", "権限ドラッグガイドを表示…", "Permission Helper HUD…") }
    public var menuResetMenuBar: String { pick("一键恢复状态栏显示", "メニューバー表示を復元", "Reset Menu Bar Visibility") }
    public var menuQuit: String { pick("退出 Douhua Bar", "Douhua Bar を終了", "Quit Douhua Bar") }

    // MARK: - Floating Bar & Command Bar
    public var includeAlwaysHiddenToggle: String { pick("含始终隐藏", "常に非表示も含む", "Include Always Hidden") }
    public var noHiddenItemsHint: String {
        pick(
            "暂无隐藏项，在「菜单栏」预览页拖入项目或按住 ⌘ 拖动图标至分隔符左侧",
            "非表示項目がありません。メニューバー設定や⌘ドラッグで追加してください",
            "No hidden items yet. Drag items in Menu Bar settings or ⌘-drag left of the divider"
        )
    }
    public var commandBarPlaceholder: String {
        pick("搜索状态栏图标、应用名或功能…", "アイコン・アプリ名を検索…", "Search menu bar items, apps, or actions…")
    }
    public var escToClose: String { pick("ESC 关闭", "ESC 閉じる", "ESC Close") }
    public var scanningPlaceholder: String { pick("正在扫描菜单栏项目…", "スキャン中…", "Scanning menu bar items…") }
    public func noMatchText(_ q: String) -> String {
        pick("没有匹配「\(q)」的状态栏图标", "「\(q)」に一致する項目はありません", "No items matching \"\(q)\"")
    }
    public var enterToTrigger: String { pick("⏎ 触发", "⏎ 実行", "⏎ Trigger") }
    public var quickProfilesLabel: String { pick("预设:", "プリセット:", "Profiles:") }
    public var toggleExpandShort: String { pick("展开", "展開", "Expand") }
    public var toggleCollapseShort: String { pick("收起", "収納", "Collapse") }

    // MARK: - Profiles, Automation, Hotkeys
    public var profilesTitle: String { pick("配置预设 (Profiles)", "プロファイル", "Profiles") }
    public var newProfilePlaceholder: String { pick("新预设名称…", "新規名…", "New profile…") }
    public var createProfileBtn: String { pick("新建", "作成", "Add") }
    public var exportProfilesBtn: String { pick("导出配置", "書き出す", "Export") }
    public var importProfilesBtn: String { pick("导入配置", "読み込む", "Import") }
    public var preferFloatingBarToggle: String { pick("悬浮栏展开", "ガラスバーで展開", "Use Douhua Bar") }
    public var autoCollapseToggle: String { pick("自动收起", "自動収納", "Auto-Collapse") }
    public func secondsSuffix(_ s: Int) -> String { pick("\(s)秒", "\(s)秒", "\(s)s") }
    public var triggersTitle: String { pick("自动化触发器 (Triggers)", "自動化トリガー", "Automation Triggers") }
    public var addTriggerTitle: String { pick("添加触发规则", "トリガーを追加", "Add Trigger") }
    public var triggerNamePlaceholder: String { pick("规则名称", "ルール名", "Rule name") }
    public var addBtn: String { pick("添加", "追加", "Add") }

    public var languageSectionTitle: String { pick("软件语言 (Language)", "表示言語 (Language)", "Display Language") }
    public var shortcutsTitle: String { pick("全局快捷键", "グローバルショートカット", "Global Hotkeys") }
    public var shortcutCommandBarTitle: String { pick("Command Bar 全局搜索", "Command Bar 検索", "Command Bar Palette") }
    public var shortcutCommandBarSub: String { pick("键盘搜索并触发任何菜单栏项目", "キーボードから即座に起動", "Search and trigger any item via keyboard") }
    public var shortcutToggleHiddenTitle: String { pick("展开 / 收起隐藏项目", "非表示エリア切替", "Toggle Hidden Items") }
    public var shortcutToggleHiddenSub: String { pick("切换顶部隐藏分隔符", "メニューバー内の表示を切替", "Expand or collapse hidden items") }
    public var shortcutFloatingBarTitle: String { pick("弹出 / 关闭 Douhua 悬浮栏", "Douhua バー切替", "Toggle Douhua Floating Bar") }
    public var shortcutFloatingBarSub: String { pick("液态玻璃悬浮展开栏", "Liquid Glass バーを表示", "Toggle the floating glass bar") }
    public var shortcutToggleOrganizeTitle: String { pick("全展开整理切换", "全展開整理モード切替", "Toggle Full Organize Mode") }
    public var shortcutToggleOrganizeSub: String { pick("一键展开或退出菜单栏全展开整理模式", "メニューバーの全アイコン展開・収納を一括切替", "Expand or exit full menu bar organizing mode") }
    public var shortcutToggleFocusModeTitle: String { pick("豆花专注模式切换", "豆花フォーカスモード切替", "Toggle Douhua Focus Mode") }
    public var shortcutToggleFocusModeSub: String { pick("一键仅保留白名单核心图标", "重要アイコンのみ残すフォーカス切替", "Toggle focus layout keeping only essential icons") }
    public var shortcutDisabledLabel: String { pick("未设置", "未設定", "Not Set") }
    public var shortcutClearTooltip: String { pick("清除并禁用此快捷键", "ショートカットをクリアして無効化", "Clear & disable shortcut") }
    public var shortcutConflictWarning: String { pick("与另一项快捷键冲突", "他のショートカットと競合しています", "Conflicts with another shortcut") }
    public var shortcutResetDefaultsBtn: String { pick("恢复默认快捷键", "デフォルトに戻す", "Reset to Defaults") }
    public var menuBarMouseShortcutsTitle: String { pick("菜单栏快捷隐藏与鼠标快捷键", "メニューバー素早い非表示とマウス操作", "Menu Bar Quick-Hide & Mouse Shortcuts") }
    public var menuBarQuickHideGestureTitle: String { pick("顶部菜单栏快捷隐藏图标", "メニューバー上でアイコンを素早く隠す", "Quick-Hide Menu Bar Icon") }
    public var menuBarQuickHideGestureSub: String { pick("按住修饰键并右键点击顶部菜单栏中的任意第三方图标，即可直接收入 Douhua 栏", "修飾キーを押しながら上部メニューバーのアイコンを右クリックして即座に隠します", "Hold modifier + right-click any top menu bar icon to hide it immediately") }
    public func quickHideModifierLabel(_ modifier: MenuBarQuickHideModifier) -> String {
        switch modifier {
        case .optionRightClick: return pick("⌥ Option + 右键", "⌥ Option + 右クリック", "⌥ Option + Right-Click")
        case .controlRightClick: return pick("⌃ Control + 右键", "⌃ Control + 右クリック", "⌃ Control + Right-Click")
        case .commandOptionRightClick: return pick("⌘ + ⌥ + 右键", "⌘ + ⌥ + 右クリック", "⌘ + ⌥ + Right-Click")
        case .shiftOptionRightClick: return pick("⇧ + ⌥ + 右键", "⇧ + ⌥ + 右クリック", "⇧ + ⌥ + Right-Click")
        case .disabled: return pick("已禁用", "無効", "Disabled")
        }
    }
    public var builtInShortcutsTitle: String { pick("内置菜单栏与 Douhua 栏手势", "組み込みメニューバー・Douhua バー操作", "Built-in Menu Bar & Douhua Bar Gestures") }
    public var builtInToggleOrganizeTitle: String { pick("点击 ••• 全展开整理", "••• クリックで全展開整理", "Toggle full organize via •••") }
    public var builtInToggleOrganizeBadge: String { pick("⌥ + 左键 •••", "⌥ + 左クリック •••", "⌥ + Click •••") }
    public var builtInQuickManageMenuTitle: String { pick("打开快速管理与新图标设置菜单", "クイック管理・新規アイコン設定", "Open quick-manage & new app menu") }
    public var builtInQuickManageMenuBadge: String { pick("右键 •••", "右クリック •••", "Right-Click •••") }
    public var builtInNativeReorderTitle: String { pick("原生拖动调整菜单栏图标顺序", "ドラッグでアイコン順序を調整", "Reorder native menu bar icons") }
    public var builtInNativeReorderBadge: String { pick("⌘ + 拖动", "⌘ + ドラッグ", "⌘ + Drag") }
    public var builtInFloatingRightClickTitle: String { pick("在 Douhua 栏触发原 App 右键菜单", "Douhua バーで元アプリの右クリックメニュー", "Trigger original app right-click menu") }
    public var builtInFloatingRightClickBadge: String { pick("右键图标", "アイコンを右クリック", "Right-Click Icon") }
    public var builtInFloatingManageTitle: String { pick("在 Douhua 栏调整图标分区 / 置顶", "Douhua バーで項目分区 / ピン留め調整", "Adjust section / pin in Douhua Bar") }
    public var builtInFloatingManageBadge: String { pick("⌥ + 右键图标", "⌥ + 右クリック", "⌥ + Right-Click") }
    public var clickBehaviorTitle: String { pick("点击、防溢出与更新自动显露", "クリック動作・保護・自動表示", "Behavior, Overflow & Show for Updates") }
    public var primaryClickLabel: String { pick("左键点击主按钮时", "クリック時の動作", "Left-Click Action") }
    public var startCollapsedToggle: String { pick("启动时自动收起隐藏项目", "起動時に自動で収納", "Collapse hidden items on launch") }
    public var overflowProtectionToggle: String { pick("将屏幕放不下的项目自动移至隐藏分区（防溢出保护）", "画面に収まらない項目を自動で隠す", "Auto-hide overflowing items when menu space is tight") }
    public var nativeMacOS27HidingToggle: String { pick("原生级隐身模式 (macOS 27 推荐)", "ネイティブ非表示モード (macOS 27 推奨)", "Native Hiding Mode (macOS 27 Recommended)") }
    public var nativeMacOS27HidingDesc: String {
        pick(
            "使用 macOS 27 MenuBarClientCore 白名单引擎由系统级隐藏图标，彻底消除 << 溢出箭头且不占用菜单栏空白分隔宽；若点击右上角时钟打不开通知中心可随时关闭。",
            "macOS 27 の MenuBarClientCore 許可リストでアイコンをシステムレベルで非表示にし、<< オーバーフロー表示を完全に防ぎます。",
            "Uses macOS 27 MenuBarClientCore allowlist assertions to hide icons natively at the system level without spacers or the << overflow chevron."
        )
    }
    public func nativeMacOS27HidingActiveStatus(_ count: Int) -> String {
        pick("原生隐藏运行中 · 已隐藏 \(count) 个应用", "ネイティブ非表示稼働中 · \(count) 件非表示", "Active · Hiding \(count) app(s)")
    }
    public var nativeMacOS27HidingInactiveStatus: String { pick("待命中（当前无待隐藏项目或已展开）", "待機中（展開中または対象なし）", "Standby (expanded or no items to hide)") }
    public var nativeMacOS27HidingUnavailableStatus: String { pick("当前系统不支持 MenuBarClientCore", "MenuBarClientCore 非対応", "MenuBarClientCore unavailable") }
    public var overflowNativeBannerTitle: String {
        pick(
            "检测到 macOS 27 系统 << 折叠了部分图标，建议开启「原生级隐身模式」彻底消除 <<",
            "macOS 27 の << によりアイコンが折り畳まれています。「ネイティブ非表示モード」を有効にすると解消できます",
            "macOS 27 is folding icons under <<. Enable Native Hiding Mode to eliminate << completely."
        )
    }
    public var overflowNativeBannerBtn: String { pick("一键开启", "今すぐ有効化", "Enable Now") }
    public var showForUpdatesToggle: String { pick("更新自动显露（隐藏图标视觉/标题变化时临时显示）", "更新時に一時表示（変化を検知）", "Show for Updates (briefly reveal hidden items when updated)") }
    public var hoverTriggerToggle: String { pick("鼠标悬停菜单栏右侧时自动展开", "右側ホバーで自動展開", "Reveal on menu bar hover") }
    public var hoverDelayLabel: String { pick("悬停延迟", "ホバー遅延", "Hover Delay") }
    public var scrollTriggerToggle: String { pick("在菜单栏滚动滚轮 / 触控板展开与收起", "スクロールで展開・収納", "Scroll on menu bar to reveal/collapse") }
    public var hideShownWhenRevealingToggle: String {
        pick(
            "展开隐藏项目时临时让出已显示图标（防止刘海屏部分图标被系统折叠）",
            "隠し項目を展開する際、表示中アイコンを一時退避（ノッチ overflow 防止）",
            "Temporarily hide shown items when revealing hidden (prevents << overflow)"
        )
    }
    public var quickHideToolbarTooltip: String {
        pick(
            "快速收纳顶部菜单栏图标 & 设置新应用默认行为",
            "上部メニューバーのアイコンを素早く隠す・新規アイコン設定",
            "Quick-hide top menu bar items & default for new apps"
        )
    }
    public var quickHideMenuHeader: String { pick("点击即可隐藏到 Douhua 栏：", "クリックして Douhua バーに隠す：", "Click to hide into Douhua Bar:") }
    public var quickHideEmptyShown: String { pick("当前顶部无多余第三方图标", "隠せるアイコンはありません", "No extra third-party items onscreen") }
    public var quickManageSubmenuTitle: String { pick("快速隐藏 / 显示图标", "アイコンを素早く隠す / 表示", "Quick Hide / Show Items") }
    public var newItemsDefaultTitle: String { pick("新打开的应用默认位置", "新しく開いたアプリの既定", "New Apps Default Placement") }
    public var newItemsPlaceOnMenuBar: String { pick("显示在顶部菜单栏（推荐）", "上部メニューバーに表示（推奨）", "Show on Top Menu Bar (Recommended)") }
    public var newItemsAutoHideToDouhua: String { pick("自动隐藏到 Douhua 栏", "Douhua バーへ自動で隠す", "Auto-Hide in Douhua Bar") }
    public var optionRightClickHint: String { pick("提示：按住 ⌥ Option + 右键顶栏图标可一键隐藏", "ヒント：⌥ Option + 右クリックで直接隠せます", "Tip: Option + Right-Click any top bar icon to hide") }
    public var newItemsBadgeTooltip: String {
        pick(
            "点击切换：新打开的图标默认显示在顶栏还是自动隐藏",
            "クリックで切替：新しいアイコンを上部表示 / 自動非表示",
            "Click to toggle whether newly opened apps appear on top bar or auto-hide"
        )
    }
    public var pressShortcutHint: String { pick("请按下组合键…", "キーを入力…", "Press shortcut…") }

    // MARK: - Permissions, Floating Drag Helper HUD & Onboarding
    public var permissionsHeader: String { pick("系统权限", "システム権限", "Permissions") }
    public var accessibilityCardTitle: String { pick("辅助功能", "アクセシビリティ", "Accessibility") }
    public var accessibilityCardDesc: String {
        pick(
            "必需：用于识别状态栏按钮、键盘点击触发与自动整理顺序。",
            "必須：項目のクリック起動や自動並べ替えに必要です。",
            "Required: Click items, trigger menus, and arrange icons."
        )
    }
    public var screenRecordingCardTitle: String { pick("屏幕录制", "画面収録", "Screen Recording") }
    public var screenRecordingCardDesc: String {
        pick(
            "可选（推荐）：用于抓取实时状态栏图标外观预览与图标更新检测；未开启时显示 App 图标。",
            "任意（推奨）：リアルタイムのアイコンプレビュー取得に使用します。未許可時はアプリアイコンを表示。",
            "Optional (Recommended): Captures live menu bar item previews and visual updates."
        )
    }
    public var enableSnapshotsToggle: String { pick("启用实时图标图像预览 (ScreenCaptureKit)", "リアルタイムアイコンプレビューを有効化", "Enable Live Item Previews (ScreenCaptureKit)") }
    public var grantedLabel: String { pick("已授予", "許可済み", "Granted") }
    public var notGrantedLabel: String { pick("未授予", "未許可", "Not Granted") }
    public var optionalNotGrantedLabel: String { pick("未授予（可选）", "未許可（任意）", "Optional") }
    public var requestAccessBtn: String { pick("请求授权", "許可をリクエスト", "Allow Access") }
    public var openSystemSettingsBtn: String { pick("打开系统设置", "システム設定", "System Settings") }
    public var openPermissionHUDBtn: String { pick("打开悬浮拖拽引导窗", "ドラッグ誘導フロートを開く", "Open Drag Helper HUD") }
    public var refreshStatusBtn: String { pick("刷新状态", "再確認", "Refresh") }
    public var diagnosticsTitle: String { pick("诊断与故障恢复", "診断と復元", "Diagnostics & Recovery") }
    public var resetVisibilityBtn: String { pick("一键恢复显示所有图标", "すべての表示を復元", "Reset Menu Bar Visibility") }
    public var restartControlCenterBtn: String { pick("重启系统控制中心", "ControlCenter を再起動", "Restart ControlCenter") }

    // Floating Permission Drag Helper HUD
    public var hudAccessibilityTitle: String { pick("辅助功能权限", "アクセシビリティ権限", "Accessibility") }
    public var hudScreenRecordingTitle: String { pick("屏幕录制权限", "画面収録権限", "Screen Recording") }
    public var hudDragInstruction: String {
        pick(
            "若列表未自动出现 Douhua Bar，请直接将左侧图标拖入系统设置列表中。",
            "一覧に Douhua Bar が表示されない場合は、左のアイコンをシステム設定へドラッグしてください。",
            "If Douhua Bar doesn't appear automatically, drag this icon straight into System Settings."
        )
    }
    public var hudLocateInFinderBtn: String { pick("在 Finder 中定位", "Finder で表示", "Reveal App") }
    public var hudTriggerPromptBtn: String { pick("触发系统弹窗", "ダイアログ再表示", "Prompt") }
    public var hudSkipDoneBtn: String { pick("完成 / 跳过", "完了 / スキップ", "Done / Skip") }

    // Onboarding Wizard
    public var onboardingWelcomeCTA: String { pick("开始使用", "はじめる", "Get Started") }
    public var onboardingNext: String { pick("下一步", "次へ", "Next") }
    public var onboardingBack: String { pick("上一步", "戻る", "Back") }
    public var onboardingFinish: String { pick("开始清理菜单栏", "メニューバーを整理開始", "Clean up your Bar") }
    public var onboardingFeaturesTitle: String { pick("菜单栏管理新体验", "メニューバー管理の新機能", "Menu Bar Management") }
    public var onboardingFeaturesSub: String { pick("专为 macOS 27 打造的液态玻璃菜单栏管家", "macOS 27 Liquid Glass 世代のスマート管理ツール", "Crafted with native Liquid Glass for macOS 27") }
    public var onboardingLayoutTitle: String { pick("选择您的整理方式", "整理モードを選択", "Layout Mode") }
    public var onboardingLayoutSub: String { pick("随时可在通用设置中更改", "後から設定画面でいつでも変更できます", "You can change this later in General settings.") }
    public var onboardingPermsTitle: String { pick("授予权限与开机设置", "権限の許可と起動設定", "Grant Permissions") }
    public var onboardingPermsSub: String {
        pick(
            "Douhua Bar 需要「辅助功能」和「MenuBar.plist 访问权限」以在 macOS 27 上丝滑管理与隐藏状态栏项目（屏幕录制为可选）。",
            "macOS 27 で項目を確実に整理・非表示にするため「アクセシビリティ」と「MenuBar.plist アクセス」を許可してください（画面収録は任意）。",
            "Grant Accessibility and Menu Bar Access (com.apple.MenuBar.plist) for full macOS 27 menu bar control. Screen Recording is optional."
        )
    }
    public var onboardingGateWarning: String {
        pick(
            "尚未检测到「辅助功能」权限，请先点击下方「请求授权」完成开启；系统确认后即可打开主界面。",
            "「アクセシビリティ」権限がまだ確認されていません。先に許可を完了してください。",
            "Waiting for Accessibility permission. Grant access above to unlock Douhua Bar."
        )
    }
    public var onboardingPlistReminder: String {
        pick(
            "建议同时授予「MenuBar.plist」访问权限：弹窗已自动定位到 com.apple.MenuBar.plist，只需直接点击「授予访问权限」。",
            "「MenuBar.plist」へのアクセス許可も推奨します：ダイアログで既に選択済みのため「アクセス権を付与」を押すだけです。",
            "Also recommended: click Allow Access on Menu Bar Access — com.apple.MenuBar.plist is pre-selected for one-click approval."
        )
    }
    public var onboardingFinishGated: String { pick("确认已获权限，进入 Douhua Bar", "権限確認完了・メイン画面へ", "Permission Confirmed — Open Douhua Bar") }
    public var onboardingSkipPreviewLink: String { pick("暂不授权，以受限预览模式进入", "権限なしでプレビューのみ開く", "Continue in Limited Preview Mode") }

    // Command Bar, Process Hygiene, Toppings, Groups, Snapshots & Migration
    public var cmdFilterAll: String { pick("全部", "すべて", "All") }
    public var cmdFilterIcons: String { pick("隐藏/全部图标", "アイコン", "Icons") }
    public var cmdFilterSubMenus: String { pick("菜单命令 ⚡", "サブメニュー ⚡", "Commands ⚡") }
    public var cmdFilterPresets: String { pick("情景预设", "プロファイル", "Presets") }
    public var cmdSubMenuBadge: String { pick("子菜单直达 ↵", "直接実行 ↵", "Run Action ↵") }
    public var cmdPresetBadge: String { pick("切换预设 ↵", "切替 ↵", "Switch ↵") }
    public var cmdFooterHints: String {
        pick(
            "↵ 执行  ⌘P 移至常驻  ⌘H 收纳隐藏  ⌘Q 退出对应App  Esc 关闭",
            "↵ 実行  ⌘P 常時表示  ⌘H 非表示  ⌘Q アプリ終了  Esc 閉じる",
            "↵ Run  ⌘P Pin  ⌘H Hide  ⌘Q Quit App  Esc Close"
        )
    }

    public var hygieneSubtitle: String { pick("按需监测状态栏驻留应用内存与活跃度，一键清理高占用僵尸进程。", "常駐アプリのメモリと使用頻度を確認し、不要プロセスを整理します。", "Inspect menu bar app memory & CPU usage and clean up heavy idle apps.") }
    public var hygieneHeavyBadge: String { pick("建议清理 · 占用高且少用", "要整理・高メモリ", "Heavy Idle") }
    public var quitAppBtn: String { pick("安全退出", "終了", "Quit App") }

    public var toppingsSubtitle: String { pick("清汤底座之上按需加料：未勾选的小料严格保持 0 内存占用与 0 监听。", "必要な拡張機能だけを選択：オフ時はメモリ消費・監視ともに 0 です。", "Modular add-ons: disabled toppings consume 0 memory and attach 0 observers.") }
    public var toppingFileBowlTitle: String { pick("跨屏文件暂存豆花碗 (File Drop Bowl)", "デスクトップ跨ぎ一時トレイ", "File Drop Bowl") }
    public var toppingFileBowlDesc: String { pick("临时存放文件与链接，切换全屏空间后随时拖出或打开。", "ファイルやリンクを一時保管し、別の操作スペースへ簡単に移動。", "Drop files or links to carry across Spaces and fullscreen apps.") }
    public var toppingAIAgentTitle: String { pick("AI Agent 与开发端口实时舱 (Live Hub)", "AI Agent ＆ 開発ポートハブ", "AI Agent & Dev Ports Hub") }
    public var toppingAIAgentDesc: String { pick("仅开启时启用：监控本地开发端口（一键打开/释放）及 Claude Code / Codex / 构建通知胶囊。", "有効時のみ動作：ローカル開発ポート管理や AI Agent 承認通知カプセルを表示。", "Active only when enabled: inspect localhost dev ports and AI Agent task status.") }
    public var notchIslandToggle: String { pick("启用顶部刘海灵动豆花胶囊", "ノッチ・ダイナミックピルを表示", "Show Top Notch Dynamic Island") }
    public var devPortsHeader: String { pick("活跃开发端口", "ローカル開発ポート", "Active Dev Ports") }
    public var openInBrowserBtn: String { pick("浏览器打开", "ブラウザで開く", "Open URL") }
    public var killPortBtn: String { pick("释放端口", "解放", "Release") }
    public var groupsSectionTitle: String { pick("聚合分组 (Groups)", "グループ管理", "Item Groups") }
    public var addGroupBtn: String { pick("新建分组", "グループ作成", "New Group") }
    public var snapshotsHeader: String { pick("历史快照回滚（最多保留 15 份）与 Dotfiles 同步", "スナップショット復元（最大15件）＆ Dotfiles 同期", "Snapshots (15 max) & Dotfiles Sync") }
    public var createSnapshotBtn: String { pick("立即保存快照", "スナップショット保存", "Save Snapshot") }
    public var restoreSnapshotBtn: String { pick("回滚恢复", "復元", "Restore") }
    public var dotfilesSyncToggle: String { pick("同步配置到 ~/.config/douhua-bar/config.json", "~/.config/douhua-bar/config.json へ同期", "Sync to ~/.config/douhua-bar/config.json") }
    public var migrationHeader: String { pick("从 Ice / Bartender 一键迁移配置", "Ice / Bartender から設定を移行", "Migrate from Ice / Bartender") }
    public var importIceBtn: String { pick("导入 Ice 配置…", "Ice 設定をインポート…", "Import Ice Config…") }
    public var importBartenderBtn: String { pick("导入 Bartender 配置…", "Bartender 設定をインポート…", "Import Bartender Config…") }
    public var clearHistoryBtn: String { pick("清空", "クリア", "Clear") }
    public var addFilesBtn: String { pick("添加暂存文件…", "ファイルを追加…", "Add Files…") }
    public var recommendedTag: String { pick("推荐", "おすすめ", "Recommended") }
    public var selectedTag: String { pick("已选择", "選択中", "Selected") }
    public var selectTag: String { pick("选择", "選択", "Select") }
    public var customTextLabel: String { pick("自定义文字 (1-4字符):", "カスタム文字 (1-4文字):", "Custom Text (1-4 chars):") }
    public var styleLabel: String { pick("样式", "スタイル", "Style") }
    public var widthLabel: String { pick("宽度", "幅", "Width") }
    public var enabledLabel: String { pick("启用", "有効", "Enabled") }

    public var followAuthorGitHubTitle: String { pick("关注作者 GitHub", "作者の GitHub", "Follow Author") }
    public var dockKeepAliveHint: String {
        pick(
            "提示：关闭窗口或从底部程序栏（Dock）退出时，Douhua Bar 将收起图标并继续在右上角状态栏后台驻留；如需彻底退出程序，请在右上角状态栏图标右键菜单中点击「退出 Douhua Bar」。",
            "ヒント：ウィンドウを閉じるか Dock から終了してもステータスバーに常駐し続けます。完全に終了するにはメニューバーアイコンの右クリックから終了してください。",
            "Tip: Closing windows or quitting from the Dock keeps Douhua Bar running in the menu bar. To quit completely, choose Quit from the menu bar icon's context menu."
        )
    }
    public var activeAIAgentsHeader: String { pick("在线 AI 助手与命令行 Agent", "稼働中の AI エージェント", "Active AI Agents") }
    public var noActiveAIAgentsHint: String { pick("暂未检测到运行中的 CLI Agent 或任务通知（可通过 douhua notify 推送）", "稼働中の AI Agent はありません", "No active CLI Agent tasks detected") }
    public var noActiveDevPortsHint: String {
        pick(
            "当前未检测到本地 Web / 后端开发端口（已自动过滤聊天软件与系统守护端口）",
            "ローカル開発サーバーのポートは検出されませんでした（チャット・システム通信は除外済み）",
            "No localhost dev server ports detected (chat apps & system daemons filtered out)"
        )
    }
    public var quitAppCompletelyBtn: String { pick("彻底退出 Douhua Bar", "Douhua Bar を完全終了", "Quit Douhua Bar Completely") }
    public var sendTestNotificationBtn: String { pick("发送测试通知", "テスト通知を送信", "Send Test Notification") }
    public var copyNotifyCLIBtn: String { pick("复制 CLI 通知命令", "通知コマンドをコピー", "Copy CLI Command") }
    public var copiedCLIBanner: String { pick("✓ 已复制 CLI 通知命令到剪贴板", "✓ 通知コマンドをコピーしました", "✓ Copied CLI notify command") }
    public var dismissBtn: String { pick("知晓", "確認", "Dismiss") }

    public var toppingSoundTitle: String { pick("实时通知铃声", "通知サウンド", "Live Notification Sound") }
    public var toppingSoundDesc: String { pick("自定义 AI Agent 与开发端口通知的提示音，支持系统内置音效、自定义本地音频或静音。", "AI Agent や開発ポート通知のサウンドをカスタマイズ（システム音・ローカル音声・無音）。", "Customize alert sound for AI Agent & dev port notifications: system sounds, custom audio, or silent.") }
    public var soundModeSystem: String { pick("系统提示音", "システム音", "System") }
    public var soundModeCustom: String { pick("自定义音频", "カスタム音声", "Custom Audio") }
    public var soundModeSilent: String { pick("静音", "無音", "Silent") }
    public var systemSoundLabel: String { pick("内置音效", "サウンド", "Sound") }
    public var chooseAudioFileBtn: String { pick("选择音频文件…", "音声を選択…", "Choose Audio…") }
    public var noCustomAudioSelected: String { pick("未选择音频（支持 .aiff / .wav / .mp3 / .m4a）", "未選択（.aiff / .wav / .mp3 / .m4a 対応）", "No file selected (.aiff / .wav / .mp3 / .m4a)") }
    public var previewSoundBtn: String { pick("试听", "試聴", "Preview") }
    public var soundVolumeLabel: String { pick("提示音量", "音量", "Volume") }

    public var autoCollapseCardTitle: String { pick("展开隐藏栏后自动收起", "展開後に自動で収納", "Auto-Collapse Expanded Bar") }
    public var autoCollapseCardDesc: String { pick("鼠标离开菜单栏或 Douhua 栏后按倒计时自动收起；点击应用外部区域也会平滑收起。", "ポインタが離れると自動で収納します。外部クリック時もスムーズに閉じます。", "Automatically collapses after the cursor leaves the menu bar or Douhua Bar, or when clicking outside.") }
    public var autoCollapseDelaySecLabel: String { pick("自动收起延迟", "自動収納までの秒数", "Auto-Collapse Delay") }

    public var clearAllNotificationsBtn: String { pick("清除通知", "通知をクリア", "Clear All") }
    public var tabAbout: String { pick("关于与许可", "概要・ライセンス", "About & Licenses") }
    public var aboutSubtitle: String { pick("版本信息、作者主页与开源软件使用许可致谢。", "バージョン情報、作者リンク、オープンソースライセンス表記。", "Version info, author links, and open-source acknowledgments.") }
    public var aboutOpenSourceTitle: String { pick("开源软件致谢与使用许可", "オープンソース謝辞・ライセンス", "Open Source Acknowledgments & Licenses") }
    public var aboutIceDesc: String {
        pick(
            "Douhua Bar 的菜单栏图标实时捕获、窗口级进程监听与分区交互架构借鉴并学习了开源项目 Ice（作者：Jordan Baird）。已获得作者许可使用，遵循 GNU General Public License v3.0（GPL-3.0）开源协议。",
            "Douhua Bar のメニューバー項目キャプチャ、プロセス監視、セクション管理の設計はオープンソースプロジェクト Ice（作者：Jordan Baird）に大きく着想を得ており、GNU General Public License v3.0（GPL-3.0）に基づいて記載しています。",
            "Douhua Bar's menu bar item image capture, window-list monitoring, and section architecture draw inspiration from the open-source project Ice by Jordan Baird, acknowledged under the GNU General Public License v3.0 (GPL-3.0)."
        )
    }
    public var aboutViewRepoBtn: String { pick("访问项目主页", "リポジトリを開く", "GitHub Repository") }
    public var aboutViewLicenseBtn: String { pick("查看 GPL-3.0 协议", "GPL-3.0 全文を見る", "View GPL-3.0 License") }
    public var aboutCheckForUpdatesBtn: String { pick("检查更新", "アップデートを確認", "Check for Updates") }
    public var aboutProjectRepoBtn: String { pick("项目仓库", "リポジトリ", "GitHub Repo") }
    public var aboutReleasesTooltip: String { pick("打开 GitHub Releases 查看最新版本", "GitHub Releases で最新バージョンを確認", "Open GitHub Releases to check for new versions") }
    public var aboutAuthorSectionTitle: String { pick("开发者与项目", "開発者・プロジェクト", "Developer & Project") }
    public var aboutShowFullLicenseToggle: String { pick("展开 GPL-3.0 许可声明", "GPL-3.0 ライセンス条項を表示", "Show GPL-3.0 License Notice") }

    // MARK: - Diagnostic Capture & Bug-Report Export
    public var diagCaptureCardTitle: String { pick("调试抓包与问题诊断", "診断キャプチャ・不具合レポート", "Diagnostic Capture & Bug Report") }
    public var diagCaptureCardDesc: String {
        pick(
            "默认关闭，保持零性能与磁盘占用。遇到 Bug 时开启抓包并复现问题（支持重启应用继续记录），导出 .zip 诊断包将包含运行追踪、设备/屏幕/刘海信息、权限与引擎状态、窗口与辅助功能原始数据、脱敏配置及最近系统日志。",
            "既定ではオフ（CPU・ディスク負荷ゼロ）。不具合発生時にオンにして再現し（再起動後も継続記録）、.zip を書き出すと動作トレース・端末/ノッチ情報・権限とエンジン状態・ウィンドウ/AX生データ・匿名化済み設定・直近システムログをまとめて収集します。",
            "Off by default with zero CPU or disk overhead. Enable to trace issues across restarts, then export a .zip bundle with runtime traces, device/display/notch geometry, permission & engine states, raw WindowServer/AX data, redacted config, and recent system logs."
        )
    }
    public var diagCaptureToggle: String { pick("启用调试抓包记录", "診断トレース記録を有効にする", "Enable Diagnostic Trace Capture") }
    public func diagStatusRecording(_ count: Int, _ sizeText: String) -> String {
        pick("正在抓包 · 已记录 \(count) 条（\(sizeText)）", "記録中 · \(count) 件（\(sizeText)）", "Recording · \(count) events (\(sizeText))")
    }
    public var diagStatusIdle: String { pick("未开启（零占用）", "停止中（負荷ゼロ）", "Idle (zero overhead)") }
    public var diagExportZipBtn: String { pick("导出诊断抓包 (.zip)…", "診断パックを書き出す (.zip)…", "Export Diagnostics (.zip)…") }
    public var diagExportingBtn: String { pick("正在收集并打包…", "収集中…", "Collecting & Zipping…") }
    public var diagOpenLogsDirBtn: String { pick("打开日志目录", "ログフォルダを開く", "Open Logs Folder") }
    public var diagClearLogsBtn: String { pick("清空抓包记录", "記録を消去", "Clear Logs") }
    public var diagClearedBanner: String { pick("已清空诊断抓包记录", "診断ログを消去しました", "Diagnostic logs cleared") }
    public func diagExportSuccessBanner(_ filename: String) -> String {
        pick("已导出诊断包：\(filename)", "診断パックを保存しました：\(filename)", "Exported diagnostics: \(filename)")
    }
    public func diagExportFailedBanner(_ reason: String) -> String {
        pick("导出诊断包失败：\(reason)", "診断パックの書き出しに失敗：\(reason)", "Diagnostic export failed: \(reason)")
    }
    public var cancelBtn: String { pick("取消", "キャンセル", "Cancel") }
    public var allowBtn: String { pick("允许", "許可", "Allow") }
    public var urlActionReset: String { pick("重置菜单栏", "メニューバーのリセット", "Reset menu bar") }
    public var urlActionClearLogs: String { pick("清除诊断日志", "診断ログの消去", "Clear diagnostic logs") }
    public var urlActionQuit: String { pick("退出应用", "アプリの終了", "Quit app") }
    public func urlActionActivate(_ target: String) -> String {
        pick("点击状态栏项“\(target)”", "メニューバー項目「\(target)」をクリック", "Click menu bar item “\(target)”")
    }
    public var urlActionDumpCatalog: String {
        pick("导出状态栏项目快照", "メニューバー一覧スナップショットの書き出し", "Export menu bar catalog snapshot")
    }
    public var urlActionDiagnosticsStart: String {
        pick("开启诊断抓包记录", "診断トレース記録の開始", "Start diagnostic trace capture")
    }
    public var urlActionDiagnosticsStop: String {
        pick("停止诊断抓包记录", "診断トレース記録の停止", "Stop diagnostic trace capture")
    }
    public var urlActionDiagnosticsExport: String {
        pick("导出诊断抓包 (.zip)", "診断パック (.zip) の書き出し", "Export diagnostic bundle (.zip)")
    }
    public var urlActionToggleOrganize: String {
        pick("切换全展开整理模式", "全展開整理モードの切替", "Toggle full organize mode")
    }
    public var urlActionSwitchProfile: String {
        pick("切换配置预设", "プロファイルの切替", "Switch profile")
    }
    public var inputSourceDisplayName: String {
        pick("输入法", "入力ソース", "Input Source")
    }
    public var diagIncludeRawTitlesToggle: String {
        pick("导出时包含原始菜单栏文字与标题（默认脱敏为哈希）", "書き出し時にメニューバー項目の原文を含める（既定はハッシュ化）", "Include raw menu bar titles in export (hashed by default)")
    }
    public var confirmActionBtn: String {
        pick("确认", "実行", "Confirm")
    }
    public var confirmSmartOrganizeTitle: String {
        pick("确认执行智能推荐整理？", "スマート整理を実行しますか？", "Run Smart Auto-Organize?")
    }
    public var confirmSmartOrganizeMessage: String {
        pick(
            "此操作将按内置规则重新分配当前预设的所有菜单栏图标分区；执行前会自动保存一份历史快照供随时回滚。",
            "内蔵ルールに従って現在のプロファイルの配置を再割り当てします。実行前に復元用スナップショットを自動保存します。",
            "This reassigns item sections in the active profile using built-in rules. A rollback snapshot will be saved automatically before applying."
        )
    }
    public var confirmDeleteProfileTitle: String {
        pick("确认删除此配置预设？", "このプロファイルを削除しますか？", "Delete this profile?")
    }
    public func confirmDeleteProfileMessage(_ name: String) -> String {
        pick(
            "删除「\(name)」前会自动保存一份历史快照，且引用该预设的自动化触发器将一并移除。",
            "「\(name)」を削除する前にスナップショットを保存し、このプロファイルを参照するトリガーも削除されます。",
            "A rollback snapshot will be saved before deleting \"\(name)\". Automation triggers targeting this profile will also be removed."
        )
    }
    public var confirmQuitAppTitle: String {
        pick("确认退出此应用？", "このアプリを終了しますか？", "Quit this application?")
    }
    public func confirmQuitAppMessage(_ appName: String) -> String {
        pick(
            "将向「\(appName)」发送正常退出请求；如有未保存文档，请先确认。",
            "「\(appName)」に終了リクエストを送信します。未保存の内容がないかご確認ください。",
            "A normal quit request will be sent to \"\(appName)\". Make sure any unsaved work is saved."
        )
    }
    public func confirmReleasePortTitle(_ port: Int, _ processName: String, _ pid: Int32) -> String {
        pick(
            "确认释放端口 \(port)（\(processName)，PID \(pid)）？",
            "ポート \(port)（\(processName)、PID \(pid)）を解放しますか？",
            "Release port \(port) (\(processName), PID \(pid))?"
        )
    }
    public var hotkeyRegisterFailed: String {
        pick("部分全局快捷键注册失败", "一部のショートカットを登録できませんでした", "Some shortcuts could not be registered")
    }
    public func urlConfirmTitle(_ action: String) -> String {
        pick("允许外部链接执行“\(action)”吗？", "外部リンクによる「\(action)」を許可しますか？", "Allow an external link to run “\(action)”?")
    }
    public func saveFailed(_ reason: String) -> String {
        pick("⚠ 保存失败：\(reason)", "⚠ 保存に失敗しました：\(reason)", "⚠ Save failed: \(reason)")
    }
    public func configCorrupt(_ backup: String?) -> String {
        if let backup {
            return pick("配置读取失败，原文件已备份为 \(backup)", "設定を読み込めません。\(backup) にバックアップしました", "Settings could not be read. Backed up as \(backup)")
        }
        return pick("配置读取失败，且备份失败", "設定の読み込みとバックアップに失敗しました", "Settings could not be read or backed up")
    }

    // MARK: - Phase 2 & 3 Features (Empty Click, Big Screen, Fallback, Triggers, Visual Diff, SubBar, Per-Item Hotkeys, System Modules)
    public var emptyMenuBarClickTitle: String { pick("点击菜单栏空白处触发", "メニューバーの空白クリックで展開", "Empty Menu Bar Click Trigger") }
    public var emptyMenuBarClickDesc: String { pick("仅在左侧应用菜单与右侧图标/刘海之间的安全空白区生效，绝不误触菜单。", "左側のアプリメニューと右側アイコン／ノッチの間の安全な空白領域でのみ動作します。", "Only fires inside safe empty space between left app menus and right status items/notch.") }
    public var emptyClickDisabled: String { pick("禁用", "オフ", "Off") }
    public var emptyClickSingle: String { pick("单击空白处", "シングルクリック", "Single Click") }
    public var emptyClickDouble: String { pick("双击空白处", "ダブルクリック", "Double Click") }

    public var bigScreenAutoExpandTitle: String { pick("外接大屏自动展开隐藏项", "大画面ディスプレイで自動展開", "Auto-Expand on Big External Display") }
    public var bigScreenAutoExpandDesc: String { pick("在无刘海且宽度达标的显示器上自动行内展开隐藏项目，回到笔记本内屏自动收起。", "ノッチなしの広いディスプレイでは自動で展開し、内蔵画面に戻ると収納します。", "Automatically expands hidden items inline on wide non-notch displays and collapses on compact screens.") }
    public var bigScreenMinWidthLabel: String { pick("大屏最小宽度", "最小画面幅", "Minimum Display Width") }

    public var overflowAutoFallbackTitle: String { pick("空间不足时自动降级为悬浮栏", "幅不足時は自動でフローティングバーに切替", "Auto-Fallback to Floating Bar on Overflow") }
    public var overflowAutoFallbackDesc: String { pick("选择行内展开但刘海右侧空间放不下隐藏图标时，自动弹出液态玻璃悬浮栏避免截断。", "インライン展開時にノッチ右側へ収まらない場合、フローティングバーで安全に表示します。", "When inline expansion cannot fit right of the notch, automatically opens the floating bar instead.") }

    public var roundTopCornersTitle: String { pick("屏幕顶部圆角遮罩", "画面上部コーナーを丸くする", "Round Top Screen Corners") }
    public var roundTopCornersRadiusLabel: String { pick("顶部圆角半径", "コーナー半径", "Corner Radius") }

    public var visualBadgeDiffToggle: String { pick("检测图标红点 / 视觉徽章变化", "アイコンのバッジ・色変化を検出", "Detect Visual Badge / Red-Dot Changes") }
    public var visualBadgeDiffDesc: String { pick("在截图刷新时通过 16×16 缩略指纹感知红点/色彩变化；原生隐藏态下不会为已隐藏图标在后台静默录屏，避免系统频闪录屏指示点。", "プレビュー更新時に16×16差分でバッジ・色変化を検知します。ネイティブ非表示中は裏で画面収録せず、収録インジケーター点滅を防ぎます。", "Detects red-dot or color badge updates via 16×16 pixel diff whenever icon snapshots refresh; skips background capture while concealed in native mode to avoid screen-recording indicator flashes.") }
    public var visualDiffThresholdLabel: String { pick("视觉变化灵敏度阈值", "変化検出しきい値", "Difference Threshold") }

    public var triggerRestorePolicyLabel: String { pick("条件结束后", "条件終了後", "When Condition Ends") }
    public var triggerRestoreKeepApplied: String { pick("保持已切换状态", "そのまま維持", "Keep Applied") }
    public var triggerRestorePrevious: String { pick("自动恢复此前状态", "元の状態に自動復帰", "Restore Previous State") }
    public var triggerCondWiFiSSID: String { pick("连接指定 Wi-Fi", "指定 Wi-Fi 接続", "Wi-Fi Network (SSID)") }
    public var triggerCondBatteryBelow: String { pick("电池电量低于阈值", "バッテリー残量低下", "Battery Below Threshold") }
    public var triggerCondTimeSchedule: String { pick("每日定时时段", "毎日の時間帯", "Daily Time Schedule") }
    public var triggerWiFiPlaceholder: String { pick("输入 Wi-Fi 名称（SSID）", "Wi-Fi 名 (SSID)", "Enter Wi-Fi SSID") }
    public var triggerBatteryThresholdLabel: String { pick("触发电量百分比", "しきい値 (%)", "Threshold (%)") }
    public var triggerStartTimeLabel: String { pick("开始时间", "開始時刻", "Start") }
    public var triggerEndTimeLabel: String { pick("结束时间", "終了時刻", "End") }

    public var subBarPinFolderToggle: String { pick("作为独立文件夹驻留顶栏（SubBar）", "メニューバーにフォルダとして常駐 (SubBar)", "Pin as Menu Bar Folder (SubBar)") }
    public var subBarPinFolderDesc: String { pick("在顶栏显示该分组专属图标，点击仅弹出此分组内的图标胶囊栏。", "専用のフォルダアイコンを常駐させ、クリックでグループ項目のみを開きます。", "Shows a dedicated status item in the menu bar that pops open only this group's items.") }

    public var perItemHotkeysTitle: String { pick("单图标直达全局快捷键", "項目別の直接ショートカット", "Per-Item Direct Hotkeys") }
    public var perItemHotkeysDesc: String { pick("为常用隐藏图标绑定专属热键，按键直接无感触发其原生菜单，无需先展开悬浮栏。", "よく使う非表示アイコンに直接キーを割り当て、バーを開かずにメニューを起動します。", "Bind global shortcuts to hidden items to pop open their native menus directly without opening the bar.") }
    public var perItemHotkeyRecordHint: String { pick("按下快捷键（Esc 清除）", "キーを押す（Esc で解除）", "Press shortcut (Esc clears)") }
    public var perItemHotkeyClearBtn: String { pick("清除", "解除", "Clear") }

    public var systemModulesManageTitle: String { pick("控制中心系统模块快捷开关", "コントロールセンター項目の表示切替", "Control Center System Modules") }
    public var systemModulesManageDesc: String { pick("直接控制 Wi-Fi、蓝牙、专注模式、电池等系统原生模块在顶栏的显示或隐藏（支持一键恢复）。", "Wi-Fi・Bluetooth・集中モード等の表示／非表示を直接切り替えられます（復元ログ付き）。", "Toggle native macOS Control Center modules directly in the menu bar with rollback journal support.") }
    public var systemModulesRestoreBtn: String { pick("恢复系统模块默认", "システム項目を復元", "Restore Journaled Modules") }

    public var wifiLocationPermissionNotice: String { pick("macOS 要求授予「定位服务」权限才能读取当前连接的 Wi-Fi 名称（SSID）。未授权时该触发器不会生效。", "macOS では現在の Wi-Fi 名（SSID）を取得するために「位置情報サービス」権限が必要です。未許可の場合このトリガーは動作しません。", "macOS requires Location Services permission to read the current Wi-Fi network name (SSID). This trigger will not fire until granted.") }
    public var wifiLocationAuthorizeBtn: String { pick("授权定位权限", "位置情報を許可", "Grant Location Access") }
    public var wifiLocationOpenSettingsBtn: String { pick("打开定位设置", "位置情報設定を開く", "Open Location Settings") }
    public var triggerScheduleSameTimeWarning: String { pick("开始时间与结束时间不能相同", "開始時刻と終了時刻は異なる必要があります", "Start and end times cannot be identical") }
    public var resetMainIconPositionBtn: String { pick("找回 / 重置主按钮位置", "メインボタンの位置をリセット", "Locate / Reset Main Icon Position") }
    public var mainIconHiddenBannerText: String { pick("您当前开启了「隐藏 Douhua Bar 状态栏主图标」，顶栏将不显示主按钮。", "「Douhua Bar メインアイコンを隠す」が有効なため、メニューバーに表示されていません。", "“Hide Douhua Bar Status Icon” is currently enabled, so the main button is hidden.") }
    public var showMainIconNowBtn: String { pick("立即显示主图标", "メインアイコンを表示", "Show Main Icon Now") }
    public var mainIconCrowdedBannerText: String { pick("检测到顶栏空间拥挤导致 Douhua Bar 主按钮被遮挡或挤出可见区。", "メニューバーの混雑により Douhua Bar のメインボタンが隠れている可能性があります。", "Menu bar crowding may have pushed Douhua Bar’s main button out of view.") }
    public var mainIconResetDoneBanner: String { pick("✓ 已恢复并定位 Douhua Bar 主按钮", "✓ Douhua Bar メインボタンを復元しました", "✓ Restored and positioned Douhua Bar main icon") }
}
