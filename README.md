# Douhua Bar

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**English** | [简体中文](README.zh-CN.md) | [日本語](README.ja.md)

A native macOS menu bar manager crafted for **Liquid Glass** (macOS 26/27), built with Swift 6, AppKit, and SwiftUI with zero third-party dependencies. Includes live **English / 简体中文 / 日本語** language switching.

## Key Features

- **Native Liquid Glass UI**: Built around `NSGlassEffectView` and SwiftUI `.glassEffect()` for the floating bar, Command Bar, Settings Organizer, and permission helper HUD.
- **Native macOS 27 Hiding Engines**: Supports Control Center Native hiding and Assessment Mode hiding (with automatic classic divider fallback), keeping hidden third-party items out of the menu bar without colliding with the notch or triggering system `<<` overflow.
- **Floating Liquid Glass Bar & Organizer**: Organize icons into **Shown**, **Hidden**, and **Always Hidden** sections with drag-and-drop reordering, custom spacers, and real-time `ScreenCaptureKit` menu bar icon previews.
- **Command Bar (`⌥ Space`)**: Fuzzy search (including Chinese Pinyin support) to locate and trigger any menu bar item or submenu directly from the keyboard.
- **Focus Mode, Show for Updates & Auto-Overflow Protection**: Temporarily reveal updated hidden items, conceal non-essential icons during Focus Mode, and automatically prevent menu bar crowding.
- **Streamlined Permission Onboarding**: Floating drag-and-drop permission helper HUD lets you drag `Douhua Bar.app` directly into System Settings for Accessibility and Screen Recording permissions.
- **Launch at Login & Built-in CLI**: Uses `SMAppService.mainApp` (with `LaunchAgents` fallback) and ships a lightweight `douhua` CLI (`toggle`, `collapse`, `expand`, `focus`, `organize`, `command`, `preset`, `notify`, `diagnostics`, `reset`).

## Requirements

- **macOS 15.0 or later** (Liquid Glass & native Control Center hiding features target macOS 26/27)
- **Xcode** with Swift 6.0+ (for building from source)
- **Permissions**:
  - **Accessibility** (required): Identify menu bar items, activate menus, and manage layout.
  - **Screen Recording** (optional): Capture live menu bar icon previews for the Floating Bar and Organizer.

## Build, Test & Package

```bash
# Run unit tests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# (Optional, recommended once) Create a stable local signing certificate
# so macOS preserves Accessibility & Screen Recording permissions across rebuilds
bash scripts/setup_signing_cert.sh

# Build "build/Douhua Bar.app"
bash scripts/build_app.sh

# Build styled installer "build/Douhua Bar.dmg"
bash scripts/build_dmg.sh

# Launch the app
open "build/Douhua Bar.app"
```

## CLI Usage

Inside the built app bundle (`Douhua Bar.app/Contents/SharedSupport/bin/douhua`):

```bash
douhua toggle          # Toggle hidden items / Floating Bar
douhua command         # Open Command Bar (⌥ Space)
douhua focus toggle    # Toggle Focus Mode
douhua organize        # Open Organizer mode
douhua settings        # Open Settings window
douhua preset <name>   # Switch saved profile/preset
douhua diagnostics     # Export diagnostic logs
douhua reset           # Reset menu bar state
```

## Acknowledgments

Douhua Bar's menu bar item image capture, window-list monitoring, and section architecture draw inspiration from [Ice](https://github.com/jordanbaird/Ice) by Jordan Baird.

## License

Douhua Bar is licensed under the **GNU General Public License v3.0 (GPL-3.0)**. See the [LICENSE](LICENSE) file for the full text.
