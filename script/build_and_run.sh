#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:-run}"
shift || true

case "$MODE" in
  run|--build-only|--test) ;;
  *) echo "Usage: script/build_and_run.sh [run|--build-only|--test] [args...]" >&2; exit 2 ;;
esac

VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
RELEASE_BUILD="${LEANBATTERY_RELEASE_BUILD:-0}"
FEED_URL="https://github.com/mattivilola/lean-battery/releases/latest/download/appcast.xml"
PUB_KEY_FILE="$ROOT_DIR/release/sparkle-public-key.txt"
PUB_KEY=""
if [[ -f "$PUB_KEY_FILE" ]]; then
  PUB_KEY="$(tr -d '[:space:]' < "$PUB_KEY_FILE")"
fi
if [[ "$RELEASE_BUILD" == "1" && -z "$PUB_KEY" ]]; then
  echo "Missing Sparkle public key in $PUB_KEY_FILE" >&2
  exit 1
fi

SOURCE_REV="$(git -C "$ROOT_DIR" rev-parse HEAD 2>/dev/null || echo "unknown")"

mkdir -p .cache/modules .cache/spm .cache/config .cache/security
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.cache/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT_DIR/.cache/modules"

SPM=(
  --cache-path "$ROOT_DIR/.cache/spm"
  --config-path "$ROOT_DIR/.cache/config"
  --security-path "$ROOT_DIR/.cache/security"
)
if [[ "${SWIFTPM_DISABLE_SANDBOX:-0}" == 1 ]]; then
  SPM+=(--disable-sandbox)
fi

if [[ "$MODE" == "--test" ]]; then
  swift test "${SPM[@]}" "$@"
  exit 0
fi

BUILD_FLAGS=("${SPM[@]}" -c release)
if [[ "$RELEASE_BUILD" == "1" || "${LEANBATTERY_UNIVERSAL:-0}" == "1" ]]; then
  BUILD_FLAGS+=(--arch arm64 --arch x86_64)
fi

swift build "${BUILD_FLAGS[@]}" --product LeanBattery
BIN_PATH="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)/LeanBattery"

APP_DIR="$ROOT_DIR/dist/LeanBattery.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$APP_DIR/Contents/Frameworks"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/LeanBattery"
chmod +x "$APP_DIR/Contents/MacOS/LeanBattery"

# Embed Sparkle.framework and add rpath.
SPARKLE_FW="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$SPARKLE_FW" ]]; then
  echo "Sparkle.framework not found at $SPARKLE_FW" >&2
  exit 1
fi
ditto "$SPARKLE_FW" "$APP_DIR/Contents/Frameworks/Sparkle.framework"

if ! otool -l "$APP_DIR/Contents/MacOS/LeanBattery" | grep -q '@executable_path/../Frameworks'; then
  install_name_tool -add_rpath '@executable_path/../Frameworks' "$APP_DIR/Contents/MacOS/LeanBattery"
fi

if [[ -f "$ROOT_DIR/branding/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/branding/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
cp "$ROOT_DIR/LICENSE" "$APP_DIR/Contents/Resources/LICENSE.txt"
if [[ -f "$ROOT_DIR/release/SPARKLE-LICENSE.txt" ]]; then
  cp "$ROOT_DIR/release/SPARKLE-LICENSE.txt" "$APP_DIR/Contents/Resources/SPARKLE-LICENSE.txt"
fi

RELEASE_BOOL="false"
if [[ "$RELEASE_BUILD" == "1" ]]; then
  RELEASE_BOOL="true"
fi

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>LeanBattery</string>
  <key>CFBundleExecutable</key>
  <string>LeanBattery</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.mattivilola.leanbattery</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>LeanBattery</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2026 Matti Vilola. MIT License.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>LeanBatteryReleaseBuild</key>
  <${RELEASE_BOOL}/>
  <key>LeanBatterySourceRevision</key>
  <string>${SOURCE_REV}</string>
  <key>SUFeedURL</key>
  <string>${FEED_URL}</string>
  <key>SUEnableAutomaticChecks</key>
  <${RELEASE_BOOL}/>
  <key>SUAutomaticallyUpdate</key>
  <${RELEASE_BOOL}/>
  <key>SUScheduledCheckInterval</key>
  <integer>86400</integer>
  <key>SUEnableSystemProfiling</key>
  <false/>
  <key>SUVerifyUpdateBeforeExtraction</key>
  <true/>
PLIST

if [[ -n "$PUB_KEY" ]]; then
  cat >> "$APP_DIR/Contents/Info.plist" <<PLIST
  <key>SUPublicEDKey</key>
  <string>${PUB_KEY}</string>
PLIST
fi

cat >> "$APP_DIR/Contents/Info.plist" <<PLIST
</dict>
</plist>
PLIST

if [[ "$RELEASE_BUILD" != "1" ]]; then
  codesign --force --deep --sign - "$APP_DIR"
fi

echo "Built $APP_DIR (v${VERSION}, release=${RELEASE_BUILD})"

if [[ "$MODE" == "run" ]]; then
  /usr/bin/open "$APP_DIR" --args "$@"
fi
