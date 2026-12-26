#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXEC_NAME="DouhuaBar"
APP_DISPLAY_NAME="Douhua Bar"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_DISPLAY_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

SWIFT_FLAGS=(
    -Xswiftc -file-prefix-map -Xswiftc "$ROOT_DIR=."
    -Xswiftc -file-prefix-map -Xswiftc "$HOME=~"
    -Xcc "-ffile-prefix-map=$ROOT_DIR=."
    -Xcc "-ffile-prefix-map=$HOME=~"
)
if [[ "${BARFLOW_DISABLE_SANDBOX:-0}" == "1" || "${DOUHUABAR_DISABLE_SANDBOX:-0}" == "1" ]]; then
    SWIFT_FLAGS+=(--disable-sandbox)
fi
if [[ -n "${DOUHUABAR_SCRATCH_PATH:-}" ]]; then
    SWIFT_FLAGS+=(--scratch-path "$DOUHUABAR_SCRATCH_PATH")
fi

echo "▶ Building $APP_DISPLAY_NAME (release)..."
swift build -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}

BIN_PATH="$(swift build -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} --show-bin-path)/$EXEC_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "✘ Binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "▶ Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$CONTENTS_DIR/SharedSupport/bin"

cp "$BIN_PATH" "$MACOS_DIR/$EXEC_NAME"
chmod +x "$MACOS_DIR/$EXEC_NAME"
# Strip local debug map paths (N_OSO/N_AST) so personal build directories are not embedded in the binary
strip -S -x "$MACOS_DIR/$EXEC_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

# Install lightweight douhua CLI helper (PRD §4.2)
cat > "$CONTENTS_DIR/SharedSupport/bin/douhua" << 'CLI_EOF'
#!/usr/bin/env bash
set -euo pipefail
CFG="$HOME/Library/Application Support/DouhuaBar/config.v1.json"
case "${1:-}" in
  toggle) open -g "douhuabar://toggle" ;;
  collapse) open -g "douhuabar://collapse" ;;
  expand) open -g "douhuabar://expand" ;;
  focus)
    STATE="${2:-toggle}"
    case "$STATE" in
      on|off|toggle) ;;
      *) echo "Invalid focus state: $STATE (expected on|off|toggle)" >&2; exit 1 ;;
    esac
    open -g "douhuabar://focus?state=$STATE"
    ;;
  organize) open "douhuabar://organize" ;;
  command) open "douhuabar://command" ;;
  settings) open "douhuabar://settings" ;;
  closewindows) open -g "douhuabar://closewindows" ;;
  reset) open -g "douhuabar://reset" ;;
  diagnostics)
    ACTION="${2:-export}"
    case "$ACTION" in
      start|on|enable|stop|off|disable|clear|open|export) ;;
      *) echo "Invalid diagnostics action: $ACTION" >&2; exit 1 ;;
    esac
    open -g "douhuabar://diagnostics?action=$ACTION"
    ;;
  quit) open "douhuabar://quit" ;;
  preset)
    if [[ $# -lt 2 ]]; then
      echo "Usage: douhua preset <name>" >&2
      exit 1
    fi
    shift
    NAME="${1:-}"
    if [[ "$NAME" == "switch" ]]; then
      if [[ $# -lt 2 ]]; then
        echo "Usage: douhua preset switch <name>" >&2
        exit 1
      fi
      shift
      NAME="${1:-}"
    fi
    ENCODED_NAME="$(/usr/bin/osascript -l JavaScript -e 'function run(argv) { return encodeURIComponent(argv[0] || ""); }' "$NAME")"
    open -g "douhuabar://preset?name=$ENCODED_NAME"
    ;;
  notify)
    shift
    PARSED="$(/usr/bin/osascript -l JavaScript - "$@" << 'JXA_EOF'
function run(argv) {
  var params = {};
  for (var i = 0; i < argv.length; i++) {
    var k = argv[i];
    if (k.indexOf("--") === 0 && i + 1 < argv.length) {
      var key = (k === "--focus-bundle") ? "focusBundle" : k.slice(2);
      params[key] = argv[i + 1];
      i++;
    }
  }
  if (!params.id || !String(params.id).trim()) params.id = "cli." + Date.now();
  if (!params.source || !String(params.source).trim()) params.source = "Agent";
  if (!params.state || !String(params.state).trim()) params.state = "info";
  if (!params.title || !String(params.title).trim()) params.title = "Task notification";
  var json = JSON.stringify(params);
  var pairs = [];
  var keys = Object.keys(params);
  for (var j = 0; j < keys.length; j++) {
    var pk = keys[j];
    pairs.push(encodeURIComponent(pk) + "=" + encodeURIComponent(params[pk]));
  }
  return json + "\n" + pairs.join("&");
}
JXA_EOF
)"
    JSON_PAYLOAD="$(printf '%s' "$PARSED" | /usr/bin/sed -n '1p')"
    QUERY="$(printf '%s' "$PARSED" | /usr/bin/sed -n '2p')"
    PRIMARY_SOCK="$HOME/Library/Application Support/DouhuaBar/douhua.sock"
    FALLBACK_SOCK="/tmp/douhuabar-$(/usr/bin/id -u)/douhua.sock"
    ACTIVE_SOCK=""
    if [[ -S "$PRIMARY_SOCK" ]]; then
      ACTIVE_SOCK="$PRIMARY_SOCK"
    elif [[ -S "$FALLBACK_SOCK" ]]; then
      ACTIVE_SOCK="$FALLBACK_SOCK"
    fi
    if [[ -n "$ACTIVE_SOCK" && -x /usr/bin/nc ]]; then
      printf '%s\n' "$JSON_PAYLOAD" | /usr/bin/nc -w 1 -U "$ACTIVE_SOCK" >/dev/null 2>&1 && exit 0
    fi
    open -g "douhuabar://notify?$QUERY"
    ;;
  notify-dismiss)
    shift
    DISMISS_ID=""
    if [[ $# -ge 2 && "${1:-}" == "--id" ]]; then
      DISMISS_ID="$2"
    elif [[ $# -ge 1 ]]; then
      DISMISS_ID="$1"
    fi
    if [[ -z "$DISMISS_ID" ]]; then
      echo "Usage: douhua notify-dismiss [--id] <id>" >&2
      exit 1
    fi
    PARSED="$(/usr/bin/osascript -l JavaScript -e 'function run(argv) { var id = argv[0] || ""; return JSON.stringify({ dismiss: id }) + "\n" + encodeURIComponent(id); }' "$DISMISS_ID")"
    JSON_PAYLOAD="$(printf '%s' "$PARSED" | /usr/bin/sed -n '1p')"
    ENCODED_ID="$(printf '%s' "$PARSED" | /usr/bin/sed -n '2p')"
    PRIMARY_SOCK="$HOME/Library/Application Support/DouhuaBar/douhua.sock"
    FALLBACK_SOCK="/tmp/douhuabar-$(/usr/bin/id -u)/douhua.sock"
    ACTIVE_SOCK=""
    if [[ -S "$PRIMARY_SOCK" ]]; then
      ACTIVE_SOCK="$PRIMARY_SOCK"
    elif [[ -S "$FALLBACK_SOCK" ]]; then
      ACTIVE_SOCK="$FALLBACK_SOCK"
    fi
    if [[ -n "$ACTIVE_SOCK" && -x /usr/bin/nc ]]; then
      printf '%s\n' "$JSON_PAYLOAD" | /usr/bin/nc -w 1 -U "$ACTIVE_SOCK" >/dev/null 2>&1 && exit 0
    fi
    open -g "douhuabar://notify?dismiss=$ENCODED_ID"
    ;;
  export)
    [[ -f "$CFG" ]] || { echo "Config not found: $CFG" >&2; exit 1; }
    cat "$CFG"
    ;;
  *)
    echo "Usage: douhua {toggle|collapse|expand|focus [on|off|toggle]|organize|command|settings|closewindows|reset|diagnostics [start|stop|clear|open|export]|quit|preset <name>|notify [--id ...] [--source ...] [--state ...] [--title ...]|notify-dismiss <id>|export}"
    exit 1
    ;;
esac
CLI_EOF
chmod +x "$CONTENTS_DIR/SharedSupport/bin/douhua"

# Create .lproj bundles for Simplified Chinese, Japanese, and English macOS system integration
mkdir -p "$RESOURCES_DIR/zh-Hans.lproj" "$RESOURCES_DIR/ja.lproj" "$RESOURCES_DIR/en.lproj"
cat > "$RESOURCES_DIR/zh-Hans.lproj/InfoPlist.strings" << 'LPROJ_EOF'
"CFBundleDisplayName" = "Douhua Bar";
"CFBundleName" = "Douhua Bar";
"NSAccessibilityUsageDescription" = "Douhua Bar 需要辅助功能权限以识别状态栏图标、通过键盘触发菜单并自动整理图标位置。";
"NSScreenCaptureUsageDescription" = "可选权限：用于截取菜单栏图标的实时图像预览，以便在整理台和 Douhua 栏中直观呈现。";
"NSLocationUsageDescription" = "可选权限：仅在您启用「连接指定 Wi-Fi」自动化触发器时，用于读取当前 Wi-Fi 名称（SSID）。";
"NSLocationWhenInUseUsageDescription" = "可选权限：仅在您启用「连接指定 Wi-Fi」自动化触发器时，用于读取当前 Wi-Fi 名称（SSID）。";
LPROJ_EOF
cat > "$RESOURCES_DIR/ja.lproj/InfoPlist.strings" << 'LPROJ_EOF'
"CFBundleDisplayName" = "Douhua Bar";
"CFBundleName" = "Douhua Bar";
"NSAccessibilityUsageDescription" = "Douhua Bar はメニューバー項目の識別、キーボード起動、およびアイコンの自動並べ替えのためにアクセシビリティ権限を必要とします。";
"NSScreenCaptureUsageDescription" = "任意権限：メニューバーアイコンのリアルタイムプレビュー取得に使用されます。";
"NSLocationUsageDescription" = "任意権限：「指定 Wi-Fi 接続」オートメーションを有効にした場合のみ、現在の Wi-Fi 名（SSID）を取得するために使用されます。";
"NSLocationWhenInUseUsageDescription" = "任意権限：「指定 Wi-Fi 接続」オートメーションを有効にした場合のみ、現在の Wi-Fi 名（SSID）を取得するために使用されます。";
LPROJ_EOF
cat > "$RESOURCES_DIR/en.lproj/InfoPlist.strings" << 'LPROJ_EOF'
"CFBundleDisplayName" = "Douhua Bar";
"CFBundleName" = "Douhua Bar";
"NSAccessibilityUsageDescription" = "Douhua Bar uses Accessibility to identify menu bar items, activate them via keyboard, and arrange items automatically.";
"NSScreenCaptureUsageDescription" = "Optional: Captures live menu bar item previews for the Organizer and Douhua Bar.";
"NSLocationUsageDescription" = "Optional: Used only when you enable a Wi-Fi SSID automation trigger to read the current Wi-Fi network name.";
"NSLocationWhenInUseUsageDescription" = "Optional: Used only when you enable a Wi-Fi SSID automation trigger to read the current Wi-Fi network name.";
LPROJ_EOF

# Generate crisp macOS 27 Liquid Glass Douhua Bar AppIcon.icns directly via CoreGraphics + ICNS container
swift - "$RESOURCES_DIR/AppIcon.icns" << 'SWIFT_EOF'
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let dstURL = URL(fileURLWithPath: CommandLine.arguments[1])
let baseSize = 1024
let cs = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: baseSize,
    height: baseSize,
    bitsPerComponent: 8,
    bytesPerRow: baseSize * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(1) }

let cardRect = CGRect(x: 80, y: 80, width: 864, height: 864)
let bgPath = CGPath(roundedRect: cardRect, cornerWidth: 205, cornerHeight: 205, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

// Creamy warm-coral to indigo-glass macOS 27 gradient
let colors = [
    CGColor(red: 0.96, green: 0.42, blue: 0.54, alpha: 1.0),
    CGColor(red: 0.43, green: 0.30, blue: 0.92, alpha: 1.0)
] as CFArray
if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(grad, start: CGPoint(x: 80, y: 944), end: CGPoint(x: 944, y: 80), options: [])
}
ctx.restoreGState()

// Soft Liquid Glass bowl/capsule emblem representing Douhua Bar
let outerPill = CGRect(x: 185, y: 392, width: 654, height: 240)
let outerPath = CGPath(roundedRect: outerPill, cornerWidth: 120, cornerHeight: 120, transform: nil)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
ctx.addPath(outerPath)
ctx.fillPath()

ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
ctx.setLineWidth(8)
ctx.addPath(outerPath)
ctx.strokePath()

// Three crisp status bar pearls inside the glass capsule
let dotRadius: CGFloat = 44
for (i, x) in [342.0, 512.0, 682.0].enumerated() {
    let alpha: CGFloat = (i == 2) ? 1.0 : 0.78
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
    ctx.fillEllipse(in: CGRect(x: x - dotRadius, y: 512 - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
}

guard let baseImg = ctx.makeImage() else { exit(1) }

func pngData(for image: CGImage, px: Int) -> Data? {
    guard let scaledCtx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: px * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    scaledCtx.interpolationQuality = .high
    scaledCtx.draw(image, in: CGRect(x: 0, y: 0, width: px, height: px))
    guard let scaled = scaledCtx.makeImage() else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, scaled, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
}

let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (tag, px) in chunks {
    guard let png = pngData(for: baseImg, px: px) else { continue }
    var len = UInt32(8 + png.count).bigEndian
    body.append(tag.data(using: .ascii)!)
    body.append(Data(bytes: &len, count: 4))
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)
try icns.write(to: dstURL)
SWIFT_EOF

# Auto-detect a stable Code Signing identity so macOS TCC (Accessibility & Screen Recording)
# preserves permissions across updates instead of invalidating on every ad-hoc rebuild.
# For public releases (DOUHUABAR_PUBLIC_RELEASE=1), prefer Developer ID Application if installed
# while avoiding personal Apple Development / local dev certificates.
SIGN_IDENTITY="${DOUHUABAR_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    if [[ "${DOUHUABAR_PUBLIC_RELEASE:-0}" == "1" ]]; then
        # Strictly anonymous ad-hoc + Hardened Runtime for public releases unless explicitly overridden
        SIGN_IDENTITY="-"
    else
        IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
        if printf '%s\n' "$IDENTITIES" | grep -q '"Douhua Bar Local Dev"'; then
            SIGN_IDENTITY="Douhua Bar Local Dev"
        else
            SIGN_IDENTITY="-"
            echo "ℹ Tip: No anonymous \"Douhua Bar Local Dev\" identity found; signing ad-hoc (TCC grants reset on rebuild)."
        fi
    fi
fi

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    echo "▶ Signing $APP_BUNDLE with stable identity: $SIGN_IDENTITY (Hardened Runtime)..."
    TIMESTAMP_FLAG="--timestamp=none"
    if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
        TIMESTAMP_FLAG="--timestamp"
    fi
    codesign --force --options runtime "$TIMESTAMP_FLAG" --sign "$SIGN_IDENTITY" "$CONTENTS_DIR/SharedSupport/bin/douhua"
    codesign --force --options runtime "$TIMESTAMP_FLAG" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    echo "▶ Signing $APP_BUNDLE (ad-hoc, Hardened Runtime)..."
    codesign --force --options runtime --timestamp=none --sign - "$CONTENTS_DIR/SharedSupport/bin/douhua"
    codesign --force --options runtime --timestamp=none --sign - "$APP_BUNDLE"
fi

echo "✔ Built successfully: $APP_BUNDLE"
echo "  You can run: open \"$APP_BUNDLE\""
