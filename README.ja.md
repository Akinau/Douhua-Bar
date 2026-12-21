# Douhua Bar

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

[English](README.md) | [简体中文](README.zh-CN.md) | **日本語**

**macOS Liquid Glass**（macOS 26/27 に最適化）向けに設計されたネイティブのメニューバー整理・管理アプリです。Swift 6、AppKit、SwiftUI のみ（外部ライブラリ依存ゼロ）で構築されており、**日本語 / 简体中文 / English** の 3 言語をアプリ内でリアルタイムに切り替えられます。

## 主な機能

- **ネイティブ Liquid Glass UI**：`NSGlassEffectView` および SwiftUI `.glassEffect()` を全面的に採用し、フローティングバー、Command Bar、設定オーガナイザー、権限ガイド HUD まで統一された質感を実現。
- **macOS 27 ネイティブ非表示エンジン**：Control Center ネイティブ非表示および Assessment Mode に対応（クラシック区切り線への自動フォールバック付き）。ノッチとの干渉やシステムの `<<` オーバーフローを避けながらアイコンをスマートに隠せます。
- **フローティングバー＆ビジュアル整理台**：ドラッグ＆ドロップでアイコンを **表示（Shown）**・**非表示（Hidden）**・**常に非表示（Always Hidden）** に分類可能。カスタムスペーサーや `ScreenCaptureKit` によるリアルタイムアイコンプレビューにも対応。
- **Command Bar（`⌥ Space`）**：グローバルショートカットで呼び出し、ファジー検索（中国語ピンイン対応）から任意のメニューバー項目やサブメニューをキーボードだけで実行できます。
- **集中モード・更新時の一時表示・オーバーフロー防止**：集中モードでの一括非表示、更新があった非表示アイコンの一時表示（Show for Updates）、プロファイル切替、混雑時の自動退避をサポート。
- **ドラッグ対応の権限ガイド HUD**：アクセシビリティおよび画面収録の設定時にガイドウィンドウを表示し、`Douhua Bar.app` をそのままシステム設定へドラッグ＆ドロップして権限を付与できます。
- **ログイン時起動＆組み込み CLI**：`SMAppService.mainApp`（ローカル署名時は `LaunchAgents` へ自動フォールバック）と、自動化に便利な `douhua` CLI を内蔵。

## 動作環境・要件

- **macOS 15.0 以降**（Liquid Glass およびネイティブ非表示機能は macOS 26/27 向け）
- **Xcode**（Swift 6.0+、ソースからビルドする場合）
- **権限**：
  - **アクセシビリティ（必須）**：メニューバー項目の識別、メニュー起動、配置管理に使用します。
  - **画面収録（任意）**：フローティングバーや整理台に表示するリアルタイムアイコンプレビューの取得に使用します。

## ビルド・テスト・パッケージング

```bash
# ユニットテストを実行
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# （任意・初回推奨）ローカル開発用署名証明書を作成
# 再ビルドのたびにアクセシビリティ・画面収録権限を再付与する手間を省けます
bash scripts/setup_signing_cert.sh

# アプリ本体 "build/Douhua Bar.app" をビルド
bash scripts/build_app.sh

# カスタム背景付きインストーラー "build/Douhua Bar.dmg" を作成
bash scripts/build_dmg.sh

# アプリを起動
open "build/Douhua Bar.app"
```

## CLI の使い方

ビルド済みアプリ内の `Douhua Bar.app/Contents/SharedSupport/bin/douhua` を利用できます：

```bash
douhua toggle          # 非表示項目 / フローティングバーを切り替え
douhua command         # Command Bar を開く（⌥ Space）
douhua focus toggle    # 集中モードを切り替え
douhua organize        # 整理モードを開く
douhua settings        # 設定ウィンドウを開く
douhua preset <name>   # 保存済みプリセットを切り替え
douhua diagnostics     # 診断ログをエクスポート
douhua reset           # メニューバー状態をリセット
```

## 謝辞

Douhua Bar のメニューバー項目キャプチャ、ウィンドウ監視、セクション設計は Jordan Baird 氏によるオープンソースプロジェクト [Ice](https://github.com/jordanbaird/Ice) に着想を得ています。

## ライセンス

Douhua Bar は **GNU General Public License v3.0（GPL-3.0）** の下で公開されています。全文は [LICENSE](LICENSE) ファイルをご確認ください。
