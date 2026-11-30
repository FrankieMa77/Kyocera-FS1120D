#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pick_sdk() {
  local candidate version
  for candidate in "${SDKROOT:-}" "$(xcrun --sdk macosx --show-sdk-path 2> /dev/null || true)" \
    /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    [ -n "$candidate" ] && [ -f "$candidate/SDKSettings.plist" ] || continue
    version="$(plutil -extract Version raw "$candidate/SDKSettings.plist" 2> /dev/null || true)"
    case "$version" in 26.*) printf '%s\n' "$candidate"; return 0 ;; esac
  done
  return 1
}
SDKROOT="$(pick_sdk)" || { echo "no macOS 26 SDK found; set SDKROOT to a MacOSX26.x.sdk"; exit 1; }
export SDKROOT
APP_NAME="Kyo Desk"
OUT="$ROOT/build/app"
APP="$OUT/$APP_NAME.app"
RES_SRC="$ROOT/app/AppResources"
ICON_DIR="$ROOT/build/app-icon"

[ -d "$SDKROOT" ] || { echo "missing SDK: $SDKROOT"; exit 1; }

cd "$ROOT/app"
SCRATCH="${KYO_SCRATCH:-build/spm/release}"
swift build -c release --scratch-path "$SCRATCH" --product KyoDeskApp
swift build -c release --scratch-path "$SCRATCH" --product kyodesk-cli
swift build -c release --scratch-path "$SCRATCH" --product rastertokyo
BIN_DIR="$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)"

if [ ! -f "$RES_SRC/AppIcon.icns" ]; then
  rm -rf "$ICON_DIR"
  mkdir -p "$ICON_DIR"
  swiftc -O "$RES_SRC/AppIconGenerator.swift" -o "$ICON_DIR/icongen"
  "$ICON_DIR/icongen" "$ICON_DIR/AppIcon.iconset"
  iconutil -c icns "$ICON_DIR/AppIcon.iconset" -o "$RES_SRC/AppIcon.icns"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/setup"
install -m 755 "$BIN_DIR/KyoDeskApp" "$APP/Contents/MacOS/$APP_NAME"
install -m 644 "$RES_SRC/Info.plist" "$APP/Contents/Info.plist"
install -m 644 "$RES_SRC/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
install -m 755 "$BIN_DIR/rastertokyo" "$APP/Contents/Helpers/rastertokyo"
for payload in setup.sh version kyfs1120.ppd; do
  [ -f "$RES_SRC/setup/$payload" ] || { echo "missing setup payload: $payload"; exit 1; }
done
install -m 755 "$RES_SRC/setup/setup.sh" "$APP/Contents/Resources/setup/setup.sh"
install -m 644 "$RES_SRC/setup/version" "$APP/Contents/Resources/setup/version"
install -m 644 "$RES_SRC/setup/kyfs1120.ppd" "$APP/Contents/Resources/setup/kyfs1120.ppd"
printf 'APPL????' > "$APP/Contents/PkgInfo"

for name in Printer Setup Common InfoPlist; do
  [ -f "$RES_SRC/$name.xcstrings" ] || { echo "missing catalog: $name.xcstrings"; exit 1; }
done
for catalog in "$RES_SRC/Printer.xcstrings" "$RES_SRC/Setup.xcstrings" "$RES_SRC/Common.xcstrings" "$RES_SRC/InfoPlist.xcstrings"; do
  xcrun xcstringstool compile --output-directory "$APP/Contents/Resources" "$catalog"
done

plutil -lint "$APP/Contents/Info.plist" > /dev/null
[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = "$(tr -d '[:space:]' < "$RES_SRC/setup/version")" ] || {
  echo "Info.plist version differs from setup/version"
  exit 1
}
strip_and_check() {
  strip -S -x "$1"
  if strings -a "$1" | grep -Eq '/(Users|home|private/var/folders)/'; then
    echo "build paths remain in $1"
    exit 1
  fi
}
strip_and_check "$APP/Contents/Helpers/rastertokyo"
strip_and_check "$APP/Contents/MacOS/$APP_NAME"
codesign --force --sign - --timestamp=none "$APP/Contents/Helpers/rastertokyo"
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/$APP_NAME"
codesign --force --sign - --timestamp=none "$APP"

CLI="$OUT/kyodesk-cli"
install -m 755 "$BIN_DIR/kyodesk-cli" "$CLI"
strip_and_check "$CLI"
codesign --force --sign - --timestamp=none "$CLI"

"$ROOT/scripts/verify-binary.sh" "$APP/Contents/MacOS/$APP_NAME" swift "$APP/Contents/Resources"
"$ROOT/scripts/verify-binary.sh" "$APP/Contents/Helpers/rastertokyo" swift
"$ROOT/scripts/verify-binary.sh" "$CLI" swift
codesign --verify --strict --deep --verbose=2 "$APP"
found=0
while IFS= read -r -d '' file; do
  if file -b "$file" | grep -q "Mach-O"; then
    found=$((found + 1))
    case "$file" in
      "$APP/Contents/MacOS/$APP_NAME"|"$APP/Contents/Helpers/rastertokyo") ;;
      *) echo "unexpected Mach-O in bundle: $file"; exit 1 ;;
    esac
  fi
done < <(find "$APP" -type f -print0)
[ "$found" -eq 2 ] || { echo "expected 2 Mach-O files in the bundle, found $found"; exit 1; }
(cd "$APP" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256) > "$OUT/MANIFEST.txt"
[ -s "$OUT/MANIFEST.txt" ] || { echo "empty manifest"; exit 1; }
echo "built $APP: arm64, macOS 26.0+, system libraries only, en/ru keys identical, signature valid, manifest written"
echo "built $CLI"
