#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Auralis"
EXEC_NAME="Auralis"
BUNDLE_ID="com.nonbytes.auralis"
GITHUB_REPO="${GITHUB_REPO:-NonBytes/auralis}"
VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.0.0")}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

INSTALL_APP=false
OPEN_APP=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_APP=true ;;
    --open) OPEN_APP=true ;;
    *)
      echo "Unknown argument: $arg"
      echo "Usage: $0 [--install] [--open]"
      exit 1
      ;;
  esac
done

echo "→ Building release binary..."
cd "$ROOT_DIR"
swift build -c release -Xlinker -dead_strip

BIN_PATH="$(swift build -c release --show-bin-path)/$EXEC_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "→ Assembling ${APP_NAME}.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$EXEC_NAME"
chmod +x "$MACOS_DIR/$EXEC_NAME"

echo "→ Generating macOS AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

if [[ -d "$ROOT_DIR/Ambient" ]]; then
  echo "→ Bundling Ambient soundscapes..."
  mkdir -p "$RESOURCES_DIR/Ambient"
  cp "$ROOT_DIR/Ambient/"*.mp3 "$RESOURCES_DIR/Ambient/" 2>/dev/null || true
fi

if [[ -d "$ROOT_DIR/Resources/Fonts" ]]; then
  echo "→ Bundling fonts (Noto Sans Thai)..."
  mkdir -p "$RESOURCES_DIR/Fonts"
  cp "$ROOT_DIR/Resources/Fonts/"* "$RESOURCES_DIR/Fonts/" 2>/dev/null || true
fi

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXEC_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>AuralisGitHubRepo</key>
    <string>${GITHUB_REPO}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.2</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Auralis uses CoreAudio process audio capture to apply your 64-bit Parametric EQ, AutoEQ, Spatial Audio, and Loudness Normalization across YouTube Music, Spotify, Apple Music, custom apps, or all macOS audio.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Auralis uses Automation to display now-playing track info, synced lyrics, and playback controls when Spotify or Apple Music is active.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Optional and only used when you click Measure Room Noise to estimate ambient noise level in memory and suggest EQ or Night Mode settings. Audio is never recorded, saved, or uploaded.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.nonbytes.auralis.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>auralis</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "→ Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP_DIR"

echo "✓ Built: $APP_DIR"

if [[ "$INSTALL_APP" == true ]]; then
  TARGET="/Applications/${APP_NAME}.app"
  echo "→ Installing to $TARGET..."
  rm -rf "$TARGET"
  cp -R "$APP_DIR" "$TARGET"
  echo "✓ Installed to $TARGET"
  APP_DIR="$TARGET"
fi

if [[ "$OPEN_APP" == true ]]; then
  echo "→ Launching ${APP_NAME}..."
  open "$APP_DIR"
fi
