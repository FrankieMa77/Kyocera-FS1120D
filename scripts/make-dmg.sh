#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Kyo Desk"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP_SRC="$BUILD/app/$APP_NAME.app"
MANIFEST="$BUILD/app/MANIFEST.txt"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$ROOT/app/AppResources/Info.plist")"
NOTE="How to open.txt"
MNT=""
PARTIAL=""

detach() {
  if [ -n "$MNT" ] && [ -d "$MNT" ]; then
    hdiutil detach "$MNT" -force > /dev/null 2>&1 || true
    rmdir "$MNT" 2> /dev/null || true
    MNT=""
  fi
}
cleanup() {
  local rc=$?
  detach
  if [ "$rc" -ne 0 ] && [ -n "$PARTIAL" ]; then
    rm -f "$PARTIAL"
    echo "dmg removed: a check failed"
  fi
  exit "$rc"
}
trap cleanup EXIT

manifest_of() {
  (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256)
}

verify_app() {
  local app="$1" file kind found=0
  codesign --verify --deep --strict "$app"
  [ -s "$MANIFEST" ] || { echo "missing manifest: $MANIFEST"; return 1; }
  [ "$(manifest_of "$app")" = "$(cat "$MANIFEST")" ] || { echo "file hashes differ from MANIFEST.txt in $app"; return 1; }
  [ -f "$app/Contents/Resources/setup/setup.sh" ] || { echo "setup.sh missing in $app"; return 1; }
  [ -f "$app/Contents/Resources/setup/kyfs1120.ppd" ] || { echo "ppd missing in $app"; return 1; }
  [ -f "$app/Contents/Helpers/rastertokyo" ] || { echo "rastertokyo missing in $app"; return 1; }
  while IFS= read -r -d '' file; do
    if file -b "$file" | grep -q "Mach-O"; then
      found=$((found + 1))
      kind=c
      if otool -L "$file" 2> /dev/null | grep -q "libswift"; then kind=swift; fi
      "$ROOT/scripts/verify-binary.sh" "$file" "$kind"
    fi
  done < <(find "$app" -type f -print0)
  [ "$found" -gt 0 ] || { echo "no executables found in $app"; return 1; }
  return 0
}

verify_dmg() {
  local dmg="$1"
  [ -f "$dmg" ] || { echo "missing dmg: $dmg"; return 1; }
  hdiutil verify "$dmg" > /dev/null
  MNT="$(mktemp -d)"
  hdiutil attach "$dmg" -readonly -nobrowse -noautoopen -mountpoint "$MNT" > /dev/null
  [ -d "$MNT/$APP_NAME.app" ] || { echo "app missing from mounted image"; return 1; }
  [ -L "$MNT/Applications" ] || { echo "Applications link missing from mounted image"; return 1; }
  [ -f "$MNT/$NOTE" ] || { echo "$NOTE missing from mounted image"; return 1; }
  verify_app "$MNT/$APP_NAME.app"
  detach
  echo "verified mounted image $dmg"
}

if [ "${1:-}" = "--verify-dmg" ]; then
  [ "$#" -eq 2 ] || { echo "usage: make-dmg.sh [--verify-dmg <file>]"; exit 2; }
  verify_dmg "$2"
  exit 0
fi
[ "$#" -eq 0 ] || { echo "usage: make-dmg.sh [--verify-dmg <file>]"; exit 2; }

SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(stat -f %m "$APP_SRC/Contents/Info.plist" 2> /dev/null || date +%s)}"
case "$SOURCE_DATE_EPOCH" in
  ''|*[!0-9]*) echo "SOURCE_DATE_EPOCH must be an integer"; exit 2 ;;
esac

[ -d "$APP_SRC" ] || { echo "missing app: $APP_SRC; run scripts/make-app.sh first"; exit 1; }
verify_app "$APP_SRC"

STAGE="$BUILD/dmg-stage"
DMG="$DIST/Kyo-Desk-$VERSION.dmg"
mkdir -p "$DIST"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
PARTIAL="$DMG"

ditto --noextattr --noqtn --norsrc "$APP_SRC" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/$NOTE" <<'TXT'
Kyo Desk - print to the Kyocera FS-1120D from your Mac

HOW TO OPEN
1. Drag "Kyo Desk" onto the "Applications" folder in this window.
2. Open Kyo Desk from the Applications folder. macOS says it could not verify
   the app: choose "Done". Kyo Desk is free and is not signed with a paid Apple
   developer account, so macOS asks you to confirm it once.
3. Open System Settings > Privacy & Security, scroll down to "Security",
   click "Open Anyway" next to Kyo Desk, enter your password and click "Open".
4. When macOS asks to allow Kyo Desk to find devices on your local network,
   click "Allow". If you clicked "Don't Allow": System Settings > Privacy &
   Security > Local Network > turn Kyo Desk on.
5. Click "Set up printer". An administrator types their name and password.

Kyo Desk must stay in the Applications folder; setup is refused anywhere else.

----------------------------------------------------------------------

Kyo Desk - печать на Kyocera FS-1120D с Mac

КАК ОТКРЫТЬ
1. Перетащите "Kyo Desk" на папку "Программы" (Applications) в этом окне.
2. Откройте Kyo Desk из папки "Программы". macOS сообщит, что не может
   проверить приложение: нажмите "Готово". Kyo Desk бесплатно и не подписано
   платной учётной записью разработчика Apple, поэтому macOS просит
   подтвердить запуск один раз.
3. Откройте Системные настройки > Конфиденциальность и безопасность,
   прокрутите вниз до раздела "Безопасность", нажмите "Всё равно открыть"
   рядом с Kyo Desk, введите пароль и нажмите "Открыть".
4. Когда macOS спросит, разрешить ли Kyo Desk находить устройства в локальной
   сети, нажмите "Разрешить". Если вы нажали "Не разрешать": Системные
   настройки > Конфиденциальность и безопасность > Локальная сеть > включите
   Kyo Desk.
5. Нажмите "Настроить принтер". Администратор вводит своё имя и пароль.

Kyo Desk должно оставаться в папке "Программы"; в другом месте настройка не
запускается.
TXT

STAMP="$(TZ=UTC date -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)"
find "$STAGE" -exec env TZ=UTC touch -h -t "$STAMP" {} +

hdiutil create -volname "Kyo Desk $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" > /dev/null
verify_dmg "$DMG"
cp "$MANIFEST" "$DIST/Kyo-Desk-$VERSION-MANIFEST.txt"
echo "built $DMG"
