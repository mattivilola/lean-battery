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

do_doctor() {
  echo "==> Checking LeanBattery release environment (${TAG})"
  local ok=1
  for bin in swift xcrun codesign security spctl ditto lipo hdiutil shasum gh python3; do
    if command -v "$bin" >/dev/null 2>&1; then
      echo "  [OK] $bin"
    else
      echo "  [MISSING] $bin"
      ok=0
    fi
  done

  if security find-identity -v -p codesigning | grep -Fq "$IDENTITY"; then
    echo "  [OK] Signing identity: $IDENTITY"
  else
    echo "  [MISSING] Signing identity: $IDENTITY"
    ok=0
  fi

  if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "  [OK] Notary profile: $NOTARY_PROFILE"
  else
    echo "  [MISSING] Notary profile: $NOTARY_PROFILE"
    ok=0
  fi

  if gh auth status >/dev/null 2>&1; then
    echo "  [OK] GitHub CLI authenticated"
  else
    echo "  [MISSING] GitHub CLI authentication"
    ok=0
  fi

  if [[ -x "$SPARKLE_BIN/generate_keys" && -x "$SPARKLE_BIN/generate_appcast" ]]; then
    local pub expected
    expected="$(tr -d '[:space:]' < "$ROOT_DIR/release/sparkle-public-key.txt")"
    pub="$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ "$pub" == "$expected" ]]; then
      echo "  [OK] Sparkle EdDSA key matches release/sparkle-public-key.txt"
    else
      echo "  [MISSING] Sparkle EdDSA key mismatch for account '$SPARKLE_ACCOUNT'"
      ok=0
    fi
  else
    echo "  [MISSING] Sparkle CLI tools in $SPARKLE_BIN (run 'make test' first)"
    ok=0
  fi

  if [[ "$ok" -ne 1 ]]; then
    echo "Doctor found missing prerequisites." >&2
    exit 1
  fi
  echo "All release prerequisites look good."
}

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
  echo "==> Building universal release LeanBattery.app (${TAG})"
  LEANBATTERY_RELEASE_BUILD=1 "$ROOT_DIR/script/build_and_run.sh" --build-only

  local archs
  archs="$(lipo -archs "$ROOT_DIR/dist/LeanBattery.app/Contents/MacOS/LeanBattery")"
  echo "==> Built architectures: $archs"
  if [[ "$archs" != *"arm64"* || "$archs" != *"x86_64"* ]]; then
    echo "Expected universal binary (arm64 + x86_64), got: $archs" >&2
    exit 1
  fi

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

extract_changelog() {
  python3 - "$ROOT_DIR/CHANGELOG.md" "$VERSION" <<'PY'
import re, sys
path, version = sys.argv[1], sys.argv[2]
text = open(path, encoding="utf-8").read()
pattern = rf"^## {re.escape(version)}(?:\s+-\s+.*)?\n(.*?)(?=^## |\Z)"
m = re.search(pattern, text, flags=re.M | re.S)
if m and m.group(1).strip():
    print(m.group(1).strip())
else:
    print(f"Release {version}.")
PY
}

do_publish() {
  for f in "$DMG_PATH" "$ZIP_PATH" "$APPCAST_PATH" "${DMG_PATH}.sha256" "${ZIP_PATH}.sha256"; do
    if [[ ! -f "$f" ]]; then
      echo "Missing release artifact: $f (run 'make release' first)" >&2
      exit 1
    fi
  done

  local notes_file="$STAGE_DIR/.release-notes.md"
  {
    echo "Signed and notarized universal macOS release (Apple Silicon + Intel) of **LeanBattery ${TAG}**."
    echo ""
    echo "### What's New"
    extract_changelog
    echo ""
    echo "### Install / Update"
    echo "- **Existing users:** Click **Check for Updates…** in the menu bar (Sparkle 2)."
    echo "- **Homebrew:** \`brew install --cask mattivilola/tap/leanbattery\`"
    echo "- **Direct download:** Open \`LeanBattery.dmg\` and drag **LeanBattery** into **Applications** (macOS 14.0+)."
  } > "$notes_file"

  echo "==> Publishing GitHub release ${TAG} on ${REPO}"
  gh release create "$TAG" \
    --repo "$REPO" \
    --title "LeanBattery ${TAG}" \
    --notes-file "$notes_file" \
    "$DMG_PATH" \
    "$ZIP_PATH" \
    "$APPCAST_PATH" \
    "${DMG_PATH}.sha256" \
    "${ZIP_PATH}.sha256"
  rm -f "$notes_file"
}

do_cask() {
  local sha_file="${DMG_PATH}.sha256"
  if [[ ! -f "$sha_file" ]]; then
    echo "Missing $sha_file (run 'make release' first)" >&2
    exit 1
  fi
  local sha
  sha="$(awk '{print $1}' "$sha_file")"
  cat <<RUBY
cask "leanbattery" do
  version "${VERSION}"
  sha256 "${sha}"

  url "https://github.com/${REPO}/releases/download/v#{version}/LeanBattery.dmg"
  name "LeanBattery"
  desc "Ultra-lean macOS menu bar battery guard for runaway CPU and stale helpers"
  homepage "https://github.com/${REPO}"

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "LeanBattery.app"
  binary "#{appdir}/LeanBattery.app/Contents/MacOS/LeanBattery", target: "leanbattery"

  zap trash: [
    "~/Library/Preferences/com.mattivilola.leanbattery.plist",
    "~/Library/Caches/com.mattivilola.leanbattery",
    "~/.config/leanbattery",
  ]
end
RUBY
}

case "$CMD" in
  doctor) do_doctor ;;
  release) do_release ;;
  publish) do_publish ;;
  cask) do_cask ;;
  *) echo "Usage: script/release.sh [doctor|release|publish|cask]" >&2; exit 2 ;;
esac
