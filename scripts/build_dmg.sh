#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXEC_NAME="DouhuaBar"
APP_DISPLAY_NAME="Douhua Bar"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_DISPLAY_NAME.app"
DMG_PATH="$BUILD_DIR/$APP_DISPLAY_NAME.dmg"
# Stage writable DMG under /tmp so local /Users/<name> paths are not embedded in DMG metadata
TMP_DMG_DIR="$(mktemp -d /tmp/douhuabar-dmg.XXXXXX)"
RW_DMG_PATH="$TMP_DMG_DIR/.rw-$APP_DISPLAY_NAME.dmg"
STAGING_DIR="$TMP_DMG_DIR/staging"
MOUNT_DIR=""

cleanup() {
    if [[ -n "$MOUNT_DIR" && -d "$MOUNT_DIR" ]]; then
        hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_DMG_DIR"
}
trap cleanup EXIT

cd "$ROOT_DIR"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

if [[ "${DOUHUABAR_REBUILD_APP:-1}" == "1" || ! -d "$APP_BUNDLE" ]]; then
    echo "▶ Building $APP_DISPLAY_NAME.app before packaging DMG..."
    DOUHUABAR_PUBLIC_RELEASE="${DOUHUABAR_PUBLIC_RELEASE:-1}" bash "$ROOT_DIR/scripts/build_app.sh"
fi

echo "▶ Verifying app signature..."
codesign -vvv "$APP_BUNDLE"

echo "▶ Preparing DMG staging directory..."
rm -rf "$STAGING_DIR" "$RW_DMG_PATH" "$DMG_PATH" "$BUILD_DIR/.dmg-bg-preview"
mkdir -p "$STAGING_DIR/.background"

ditto "$APP_BUNDLE" "$STAGING_DIR/$APP_DISPLAY_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "▶ Rendering Liquid Glass Douhua Bar DMG background..."
swift "$ROOT_DIR/scripts/generate_dmg_bg.swift" \
    "$STAGING_DIR/.background/bg_1x.png" \
    "$STAGING_DIR/.background/bg_2x.png"
tiffutil -cathidpicheck \
    "$STAGING_DIR/.background/bg_1x.png" \
    "$STAGING_DIR/.background/bg_2x.png" \
    -out "$STAGING_DIR/.background/background.tiff"
rm -f "$STAGING_DIR/.background/bg_1x.png" "$STAGING_DIR/.background/bg_2x.png"

echo "▶ Creating writable staging DMG..."
hdiutil create \
    -size 48m \
    -fs HFS+ \
    -volname "$APP_DISPLAY_NAME" \
    -type UDIF \
    -ov \
    "$RW_DMG_PATH" >/dev/null

echo "▶ Mounting writable DMG to apply Finder layout..."
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG_PATH")"
MOUNT_DIR="$(printf '%s\n' "$ATTACH_OUT" | awk -F'\t' 'NF >= 3 && $NF != "" { print $NF; exit }')"
if [[ -z "$MOUNT_DIR" || ! -d "$MOUNT_DIR" ]]; then
    echo "✘ Failed to mount writable DMG" >&2
    exit 1
fi

ditto "$STAGING_DIR" "$MOUNT_DIR"

if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$MOUNT_DIR/.VolumeIcon.icns"
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -c icnC "$MOUNT_DIR/.VolumeIcon.icns" || true
        SetFile -a C "$MOUNT_DIR" || true
    fi
fi

# Apply Finder Icon View layout (custom background, hidden chrome, exact pedestal positions)
VOL_NAME="$(basename "$MOUNT_DIR")"
osascript - "$VOL_NAME" "$MOUNT_DIR" "$APP_DISPLAY_NAME.app" << 'OSA_EOF'
on run argv
    set volName to item 1 of argv
    set mountPath to item 2 of argv
    set appFileName to item 3 of argv
    set bgAlias to (POSIX file (mountPath & "/.background/background.tiff")) as alias

    tell application "Finder"
        tell disk volName
            open
            delay 1.0
            set current view of container window to icon view
            delay 0.3
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            try
                set pathbar visible of container window to false
            end try
            try
                set sidebar width of container window to 0
            end try
            set bounds of container window to {220, 140, 900, 616}
            tell icon view options of container window
                set arrangement to not arranged
                set icon size to 104
                set text size to 13
                set shows item info to false
                set background picture to bgAlias
            end tell
            set position of item appFileName of container window to {185, 244}
            set position of item "Applications" of container window to {495, 244}
            update without registering applications
            delay 1.2
            close
            open
            delay 1.2
            set bounds of container window to {220, 140, 900, 616}
            update without registering applications
            delay 1.0
            close
        end tell
    end tell
end run
OSA_EOF

sync
sleep 1

if [[ -f "$MOUNT_DIR/.DS_Store" ]]; then
    echo "✔ Finder .DS_Store layout written ($(wc -c < "$MOUNT_DIR/.DS_Store" | tr -d ' ') bytes)"
else
    echo "✘ Warning: .DS_Store was not generated in $MOUNT_DIR" >&2
fi

hdiutil detach "$MOUNT_DIR" >/dev/null
MOUNT_DIR=""

echo "▶ Converting to compressed read-only DMG at $DMG_PATH..."
hdiutil convert "$RW_DMG_PATH" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -ov \
    -o "$DMG_PATH" >/dev/null

rm -f "$RW_DMG_PATH"

echo "▶ Verifying DMG image integrity..."
hdiutil verify "$DMG_PATH"

echo "✔ Styled DMG created successfully: $DMG_PATH"
ls -lh "$DMG_PATH"
