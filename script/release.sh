#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CMD="${1:-release}"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
TAG="v${VERSION}"
REPO="${GITHUB_REPO:-mattivilola/lean-battery}"
IDENTITY="${CODESIGN_IDENTITY:-Developer ID Application: Matti Vilola (MM233FKU38)}"
NOTARY_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-lean-vs-code}"
SPARKLE_ACCOUNT="${SPARKLE_KEYCHAIN_ACCOUNT:-LeanBattery}"

STAGE_DIR="$ROOT_DIR/dist/releases/${TAG}"
APP_BUNDLE="$STAGE_DIR/LeanBattery.app"
ZIP_PATH="$STAGE_DIR/LeanBattery.zip"
DMG_PATH="$STAGE_DIR/LeanBattery.dmg"
APPCAST_PATH="$STAGE_DIR/appcast.xml"
SPARKLE_BIN="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin"

sign_app() {
  local bundle="$1"
  local fw="$bundle/Contents/Frameworks/Sparkle.framework"
  local ver="$fw/Versions/Current"
  local nested=(
    "$ver/XPCServices/Downloader.xpc"
    "$ver/XPCServices/Installer.xpc"
    "$ver/Autoupdate"
    "$ver/Updater.app"
    "$fw"
  )
  for comp in "${nested[@]}"; do
    if [[ ! -e "$comp" ]]; then
      echo "Missing Sparkle component: $comp" >&2
      exit 1
    fi
    codesign --force --options runtime --timestamp \
      --preserve-metadata=identifier,entitlements \
      --sign "$IDENTITY" "$comp"
  done
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$bundle"
}

do_release() {
  echo "==> Building release LeanBattery.app (${TAG})"
  LEANBATTERY_RELEASE_BUILD=1 "$ROOT_DIR/script/build_and_run.sh" --build-only

  rm -rf "$STAGE_DIR"
  mkdir -p "$STAGE_DIR"
  ditto "$ROOT_DIR/dist/LeanBattery.app" "$APP_BUNDLE"

  echo "==> Signing LeanBattery.app and Sparkle.framework"
  sign_app "$APP_BUNDLE"
  codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

  echo "==> Submitting LeanBattery.app for notarization (profile: ${NOTARY_PROFILE})"
  local submit_zip="$STAGE_DIR/.notary-submit.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$submit_zip"
  xcrun notarytool submit "$submit_zip" --keychain-profile "$NOTARY_PROFILE" --wait
  rm -f "$submit_zip"

  echo "==> Stapling notarization ticket to LeanBattery.app"
  xcrun stapler staple "$APP_BUNDLE"
  spctl --assess --type execute --verbose=4 "$APP_BUNDLE"

  echo "==> Creating stapled LeanBattery.zip (for Sparkle & direct download)"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

  echo "==> Creating signed & notarized LeanBattery.dmg"
  local dmg_root="$STAGE_DIR/.dmg-root"
  rm -rf "$dmg_root"
  mkdir -p "$dmg_root"
  ditto "$APP_BUNDLE" "$dmg_root/LeanBattery.app"
  ln -s /Applications "$dmg_root/Applications"
  hdiutil create -volname "LeanBattery" -srcfolder "$dmg_root" -ov -format UDZO "$DMG_PATH"
  rm -rf "$dmg_root"
  codesign --force --timestamp --sign "$IDENTITY" "$DMG_PATH"
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"

  echo "==> Generating Sparkle appcast.xml (account: ${SPARKLE_ACCOUNT})"
  local appcast_in="$STAGE_DIR/.appcast-input"
  rm -rf "$appcast_in"
  mkdir -p "$appcast_in"
  cp "$ZIP_PATH" "$appcast_in/LeanBattery.zip"
  "$SPARKLE_BIN/generate_appcast" \
    --account "$SPARKLE_ACCOUNT" \
    --download-url-prefix "https://github.com/${REPO}/releases/download/${TAG}/" \
    --maximum-versions 1 \
    --maximum-deltas 0 \
    --versions "$VERSION" \
    -o "$APPCAST_PATH" \
    "$appcast_in"
  rm -rf "$appcast_in"

  echo "==> Writing SHA-256 checksums"
  (cd "$STAGE_DIR" && shasum -a 256 LeanBattery.zip > LeanBattery.zip.sha256)
  (cd "$STAGE_DIR" && shasum -a 256 LeanBattery.dmg > LeanBattery.dmg.sha256)

  echo "==> Release staged in $STAGE_DIR"
  ls -lh "$STAGE_DIR"
}

do_publish() {
  for f in "$DMG_PATH" "$ZIP_PATH" "$APPCAST_PATH" "${DMG_PATH}.sha256" "${ZIP_PATH}.sha256"; do
    if [[ ! -f "$f" ]]; then
      echo "Missing release artifact: $f (run 'make release' first)" >&2
      exit 1
    fi
  done

  echo "==> Publishing GitHub release ${TAG} on ${REPO}"
  gh release create "$TAG" \
    --repo "$REPO" \
    --title "LeanBattery ${TAG}" \
    --notes "Signed and notarized macOS release of LeanBattery ${TAG}.

- **Install:** Download \`LeanBattery.dmg\`, open it, and drag **LeanBattery** into **Applications** (or unzip \`LeanBattery.zip\`).
- **Auto-updates:** Powered by Sparkle 2 (checks once every 24 hours, or click **Check for Updates…** in the menu bar)." \
    "$DMG_PATH" \
    "$ZIP_PATH" \
    "$APPCAST_PATH" \
    "${DMG_PATH}.sha256" \
    "${ZIP_PATH}.sha256"
}

case "$CMD" in
  release) do_release ;;
  publish) do_publish ;;
  *) echo "Usage: script/release.sh [release|publish]" >&2; exit 2 ;;
esac
