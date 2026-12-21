# Douhua Bar

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

[English](README.md) | **简体中文** | [日本語](README.ja.md)

一款专为 **macOS Liquid Glass**（深度适配 macOS 26/27）打造的原生状态栏整理与管理工具，使用 Swift 6、AppKit 与 SwiftUI 编写（零第三方依赖），内置 **简体中文 / 日本語 / English** 三语实时热切换。

## 核心亮点

- **原生 Liquid Glass 液态玻璃体验**：全面运用 `NSGlassEffectView` 与 SwiftUI `.glassEffect()` 材质，贯穿悬浮栏、Command Bar、设置整理台与权限引导浮窗。
- **macOS 27 原生隐藏引擎**：支持 Control Center 原生隐藏与 Assessment Mode 隐藏（并具备经典分隔条回退），在不挤压刘海、不触发系统 `<<` 溢出的前提下优雅收纳第三方状态栏图标。
- **悬浮玻璃栏与可视化整理台**：支持将状态栏图标拖拽划分至 **显示的项目（Shown）**、**隐藏项目（Hidden）**、**始终隐藏（Always Hidden）**，支持自定义间隔条（Spacers），并通过 `ScreenCaptureKit` 实时捕获状态栏真实图标预览。
- **Command Bar 快捷搜索（`⌥ Space`）**：全局热键唤起，支持英文与中文拼音模糊搜索，直接回车触发任意菜单栏图标或子菜单。
- **专注模式、更新自动显露与防溢出保护**：支持一键隐藏非必要图标、隐藏项状态更新时临时显露（Show for Updates）、配置预设切换以及自动防拥挤保护。
- **拖拽式权限引导浮窗**：授权时弹出底部悬浮窗，可直接拖出 `Douhua Bar.app` 图标放进系统设置的「辅助功能」或「屏幕录制」列表，并实时监听授权状态。
- **开机自启动与内置 CLI**：优先使用 `SMAppService.mainApp`（本地签名环境自动回退 `LaunchAgents`），内置轻量命令行工具 `douhua` 方便自动化脚本集成。

## 运行与编译环境

- **macOS 15.0 及以上**（Liquid Glass 与原生隐藏引擎深度适配 macOS 26/27）
- **Xcode**（含 Swift 6.0+，仅从源码编译时需要）
- **系统权限**：
  - **辅助功能（必需）**：用于识别状态栏项目、触发菜单及管理排布。
  - **屏幕录制（可选）**：用于截取状态栏图标实时预览，呈现在悬浮栏与整理台中。

## 编译、测试与打包

```bash
# 运行单元测试
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# （可选，推荐首次执行一次）生成稳定的本地开发签名证书
# 避免每次重新打包后 macOS 要求重新授予辅助功能/屏幕录制权限
bash scripts/setup_signing_cert.sh

# 打包为标准应用 "build/Douhua Bar.app"
bash scripts/build_app.sh

# 打包带排版背景的安装镜像 "build/Douhua Bar.dmg"
bash scripts/build_dmg.sh

# 启动应用
open "build/Douhua Bar.app"
```

## 命令行工具（CLI）

内置脚本位于 `Douhua Bar.app/Contents/SharedSupport/bin/douhua`：

```bash
douhua toggle          # 切换隐藏项 / 悬浮栏
douhua command         # 唤起 Command Bar（⌥ Space）
douhua focus toggle    # 开关专注模式
douhua organize        # 进入整理模式
douhua settings        # 打开设置窗口
douhua preset <name>   # 切换配置预设
douhua diagnostics     # 导出诊断日志
douhua reset           # 一键重置菜单栏状态
```

## 开源致谢

Douhua Bar 的菜单栏图标实时捕获、窗口级进程监听与分区交互设计借鉴并学习了开源项目 [Ice](https://github.com/jordanbaird/Ice)（作者：Jordan Baird）。

## 许可协议

Douhua Bar 采用 **GNU General Public License v3.0（GPL-3.0）** 开源协议，完整条款请参阅仓库根目录下的 [LICENSE](LICENSE) 文件。
