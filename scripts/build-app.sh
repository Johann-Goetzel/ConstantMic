#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

# Load optional gitignored local signing/bundle overrides
if [[ -f "$ROOT_DIR/.env.local" ]]; then
  # shellcheck disable=SC1091
  source "$ROOT_DIR/.env.local"
fi

APP_NAME="ConstantMic"
BUNDLE_ID="${BUNDLE_ID:-com.constantmic.app}"
VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
INSTALL_TO_APPS=false
UNIVERSAL=false

for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_TO_APPS=true
      ;;
    --no-install)
      INSTALL_TO_APPS=false
      ;;
    --universal)
      UNIVERSAL=true
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      echo "Usage: $0 [--install | --no-install] [--universal]" >&2
      exit 1
      ;;
  esac
done

ARCH_FLAGS=()
if [[ "$UNIVERSAL" == true ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

# Optional extra flags passed to `swift build` (e.g. --disable-sandbox in sandboxed CI)
SWIFT_BUILD_FLAGS_ARRAY=()
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
  # shellcheck disable=SC2206
  SWIFT_BUILD_FLAGS_ARRAY=(${SWIFT_BUILD_FLAGS})
fi

if [[ "$UNIVERSAL" == true ]]; then
  echo "==> Building $APP_NAME (release, universal arm64 + x86_64)..."
else
  echo "==> Building $APP_NAME (release)..."
fi
swift build -c release \
  ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  ${SWIFT_BUILD_FLAGS_ARRAY[@]+"${SWIFT_BUILD_FLAGS_ARRAY[@]}"}

BIN_DIR="$(swift build -c release \
  ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  ${SWIFT_BUILD_FLAGS_ARRAY[@]+"${SWIFT_BUILD_FLAGS_ARRAY[@]}"} \
  --show-bin-path)"
EXECUTABLE="$BIN_DIR/$APP_NAME"

if [[ ! -f "$EXECUTABLE" ]]; then
  echo "Error: compiled executable not found at $EXECUTABLE" >&2
  exit 1
fi

APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# SwiftPM records the minimum macOS version as the SDK version. macOS then runs the app in a
# compatibility mode with an outdated look and wrong popover margins. Record the real SDK.
vtool -set-build-version macos 14.2 "$(xcrun --sdk macosx --show-sdk-version)" -replace \
  -output "$MACOS_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME" 2>/dev/null

echo "==> Generating app icon..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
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
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.2</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>ConstantMic opens a silent, discarded CoreAudio input stream solely to keep your Continuity Camera iPhone microphone awake and eliminate startup lag. No audio is ever recorded, analyzed, or transmitted.</string>
</dict>
</plist>
EOF

echo "==> Signing $APP_BUNDLE (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [[ "$INSTALL_TO_APPS" == true ]]; then
  DEST="/Applications/$APP_NAME.app"
  WAS_RUNNING=false
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    WAS_RUNNING=true
    echo "==> Stopping running $APP_NAME..."
    pkill -TERM -x "$APP_NAME" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      if ! pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        break
      fi
      sleep 0.2
    done
  fi
  echo "==> Installing to $DEST..."
  rm -rf "$DEST"
  cp -R "$APP_BUNDLE" "$DEST"
  echo "==> Installed: $DEST"
  if [[ "$WAS_RUNNING" == true ]]; then
    echo "==> Relaunching $APP_NAME..."
    open "$DEST"
  fi
fi
