#!/bin/bash
set -u

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
SCRIPT=$REPO/app/AppResources/setup/setup.sh
BUNDLED_PPD=$REPO/app/AppResources/setup/kyfs1120.ppd
BUNDLED_VERSION=$REPO/app/AppResources/setup/version
DRV=$REPO/kyocera-fs1120d.drv

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
QUEUE=Kyocera_FS_1120D
URI=socket://card-example.local:9100
URI2=socket://192.0.2.10:9100
SHARE_URI=ipp://host-example.local/printers/Kyocera_FS_1120D
USB_URI='usb://Kyocera/FS-1120D?serial=EXAMPLE123'
FILTER=/Library/Printers/KyoDesk/Filter/rastertokyo
SUPPORT='/Library/Application Support/KyoDesk'

check() {
  if eval "$2"; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL: $CASE: $1"
  fi
}

world() {
  (cd "$R" && find . -path ./tmp -prune -o -print | LC_ALL=C sort | while IFS= read -r entry; do
    if [ -f "$entry" ] && [ ! -L "$entry" ]; then cksum "$entry"; else echo "$entry"; fi
  done)
  echo "default=$(cat "$CTL/default" 2> /dev/null)"
}

stub() {
  {
    echo '#!/bin/sh'
    echo "LOG='$LOG'"
    echo "CTL='$CTL'"
    echo "ROOTDIR='$R'"
    echo "REGEN='$T/regen.sh'"
    echo "$2"
  } > "$TOOLS/$1"
  chmod 755 "$TOOLS/$1"
}

fresh() {
  CASE=$1
  T=$WORK/$1
  R=$T/root
  TOOLS=$T/tools
  CTL=$T/ctl
  LOG=$T/calls.log
  APP=$T/app
  SETUP=$APP/Contents/Resources/setup
  mkdir -p "$R/Library/Printers" "$R/Library/Application Support" "$R/etc/cups/ppd" "$R/tmp" "$TOOLS" "$CTL/q" "$SETUP" "$APP/Contents/Helpers"
  : > "$LOG"
  cp "$SCRIPT" "$SETUP/setup.sh"
  cp "$BUNDLED_PPD" "$SETUP/kyfs1120.ppd"
  cp "$BUNDLED_VERSION" "$SETUP/version"
  printf 'filter-v1\n' > "$APP/Contents/Helpers/rastertokyo"
  cat > "$T/regen.sh" << 'REGEN'
conf="$ROOTDIR/etc/cups/printers.conf"
: > "$conf"
default=$(cat "$CTL/default" 2> /dev/null)
for f in "$CTL"/q/*.uri; do
  [ -e "$f" ] || continue
  name=$(basename "$f" .uri)
  tag=Printer
  [ "$name" != "$default" ] || tag=DefaultPrinter
  {
    echo "<$tag $name>"
    echo "DeviceURI $(cat "$f")"
    echo "Shared $(cat "$CTL/q/$name.shared")"
    echo "ErrorPolicy $(cat "$CTL/q/$name.policy")"
    echo "</$tag>"
  } >> "$conf"
done
[ -s "$conf" ] || rm -f "$conf"
REGEN
  stub lpadmin 'echo "lpadmin $*" >> "$LOG"
prev=""; q=""; ppd=""; uri=""; shared=""; policy=""; enable=0; defq=""; remove=""
for a in "$@"; do
  case "$prev" in
    -x) remove=$a ;;
    -p) q=$a ;;
    -P) ppd=$a ;;
    -v) uri=$a ;;
    -d) defq=$a ;;
    -o) case "$a" in printer-is-shared=*) shared=${a#*=} ;; printer-error-policy=*) policy=${a#*=} ;; esac ;;
  esac
  [ "$a" != "-E" ] || enable=1
  prev=$a
done
if [ -e "$CTL/fail-lpadmin" ] && [ "$enable" = 1 ]; then exit 1; fi
if [ -n "$remove" ]; then
  rm -f "$CTL/q/$remove".* "$ROOTDIR/etc/cups/ppd/$remove.ppd"
  [ "$(cat "$CTL/default" 2> /dev/null)" != "$remove" ] || rm -f "$CTL/default"
elif [ -n "$defq" ]; then
  echo "$defq" > "$CTL/default"
else
  [ -z "$uri" ] || echo "$uri" > "$CTL/q/$q.uri"
  [ -z "$shared" ] || { [ "$shared" = true ] && echo Yes || echo No; } > "$CTL/q/$q.shared"
  [ -z "$policy" ] || echo "$policy" > "$CTL/q/$q.policy"
  [ -z "$ppd" ] || cp "$ppd" "$ROOTDIR/etc/cups/ppd/$q.ppd"
fi
. "$REGEN"
exit 0'
  stub lpstat 'echo "lpstat $*" >> "$LOG"
case "$1" in
  -p) [ -e "$CTL/q/$2.uri" ] ;;
  -o) [ ! -f "$CTL/jobs-$2" ] || cat "$CTL/jobs-$2" ;;
  -d) if [ -f "$CTL/default" ]; then echo "system default destination: $(cat "$CTL/default")"; else echo "no system default destination"; fi ;;
esac'
  stub cupsenable 'echo "cupsenable $*" >> "$LOG"
[ ! -e "$CTL/fail-cupsenable" ]'
  stub cupsaccept 'echo "cupsaccept $*" >> "$LOG"'
  stub xattr 'echo "xattr $*" >> "$LOG"'
  stub codesign 'echo "codesign $*" >> "$LOG"
[ ! -e "$CTL/fail-codesign" ]'
}

add_queue() {
  name=$1
  printf '%s\n' "$2" > "$CTL/q/$name.uri"
  printf '%s\n' "$3" > "$CTL/q/$name.shared"
  printf '%s\n' "$4" > "$CTL/q/$name.policy"
  printf '%s\n' "$5" > "$R/etc/cups/ppd/$name.ppd"
  if [ "${6:-}" = default ]; then echo "$name" > "$CTL/default"; fi
  ROOTDIR=$R CTL=$CTL sh "$T/regen.sh"
}

baseline() { BASE_WORLD=$(world); }

run() {
  OUT=$(/bin/sh "$SETUP/setup.sh" --root "$R" --tools "$TOOLS" "$@" 2>&1)
  RC=$?
}

calls() { cat "$LOG"; }
mode_of() { stat -f %Lp "$R$1"; }
RECEIPT_FILE() { printf '%s' "$R$SUPPORT/receipt.plist"; }
plist_get() { /usr/bin/plutil -extract "$1" raw -o - "$(RECEIPT_FILE)" 2> /dev/null; }
backup_file() { printf '%s' "$R$SUPPORT/backup/$QUEUE.$1"; }

PASSTHROUGH_PPD='*PPD-Adobe: "4.3"
*NickName: "Kyocera FS-1120D passthrough"
*cupsFilter: "application/vnd.cups-postscript 0 -"'
STAGE1_PPD='*PPD-Adobe: "4.3"
*NickName: "Kyocera FS-1120D, host raster"
*cupsFilter: "application/vnd.cups-raster 50 rastertohp"
*cupsFilter: "application/vnd.cups-command 0 /Library/Printers/KyoDesk/Filter/commandtokyopjl"
*cupsCommands: "ReportLevels ReportStatus SetDefault"'
OTHER_PPD='*PPD-Adobe: "4.3"
*NickName: "Example Other Printer"'

fresh create
add_queue Other_Printer 'usb://Example/Other?serial=EXAMPLE456' Yes retry-job "$OTHER_PPD" default
baseline
run install "$QUEUE" "$URI" default
check "create exit 0" '[ $RC -eq 0 ]'
check "filter installed" '[ -f "$R$FILTER" ] && cmp -s "$R$FILTER" "$APP/Contents/Helpers/rastertokyo"'
check "filter mode 755" '[ "$(mode_of $FILTER)" = 755 ]'
check "signature verified before install" 'calls | grep -q "^codesign --verify --strict"'
check "quarantine stripped" 'calls | grep -q "^xattr -d com.apple.quarantine .*rastertokyo"'
check "lpadmin line" 'calls | grep -q "^lpadmin -p $QUEUE -E -v $URI -P .*kyfs1120.ppd -o printer-is-shared=false -o printer-error-policy=retry-job$"'
check "enabled and accepting" 'calls | grep -q "^cupsenable $QUEUE" && calls | grep -q "^cupsaccept $QUEUE"'
check "default set" 'calls | grep -q "^lpadmin -d $QUEUE$" && [ "$(cat "$CTL/default")" = "$QUEUE" ]'
check "queue state" '[ "$(cat "$CTL/q/$QUEUE.shared")" = No ] && [ "$(cat "$CTL/q/$QUEUE.policy")" = retry-job ] && [ "$(cat "$CTL/q/$QUEUE.uri")" = "$URI" ]'
check "queue uses bundled ppd" 'cmp -s "$R/etc/cups/ppd/$QUEUE.ppd" "$BUNDLED_PPD"'
check "receipt is a plist" '/usr/bin/plutil -lint "$(RECEIPT_FILE)" > /dev/null'
check "receipt created" '[ "$(plist_get created)" = true ] && [ "$(plist_get queueName)" = "$QUEUE" ] && [ "$(plist_get version)" = "$(cat "$BUNDLED_VERSION")" ]'
check "receipt has no previous values" '[ -z "$(plist_get previousURI)" ] && [ "$(plist_get backupPath)" = "$SUPPORT/backup" ]'
check "stash removed" '[ -z "$(ls "$R/tmp")" ]'
AFTER_FIRST=$(world)
: > "$LOG"
run install "$QUEUE" "$URI" default
check "idempotent exit 0" '[ $RC -eq 0 ]'
check "idempotent world unchanged" '[ "$(world)" = "$AFTER_FIRST" ]'
check "idempotent receipt still created" '[ "$(plist_get created)" = true ]'
run install "$QUEUE" "$URI2" default
check "repair exit 0" '[ $RC -eq 0 ] && [ "$(cat "$CTL/q/$QUEUE.uri")" = "$URI2" ]'
check "repair keeps created flag" '[ "$(plist_get created)" = true ]'
printf '0.3.0\n' > "$SETUP/version"
printf 'filter-v2\n' > "$APP/Contents/Helpers/rastertokyo"
run install "$QUEUE" "$URI" default
check "update replaces filter" '[ $RC -eq 0 ] && grep -q filter-v2 "$R$FILTER" && [ "$(plist_get version)" = 0.3.0 ]'
: > "$LOG"
run uninstall
check "uninstall exit 0" '[ $RC -eq 0 ]'
check "created queue removed" 'calls | grep -q "^lpadmin -x $QUEUE$" && [ ! -e "$CTL/q/$QUEUE.uri" ]'
check "created uninstall restores previous default" '[ "$(cat "$CTL/default")" = Other_Printer ]'
check "created uninstall world equals baseline" '[ "$(world)" = "$BASE_WORLD" ]'
check "created uninstall removes filter" '[ ! -e "$R$FILTER" ] && [ ! -d "$R/Library/Printers/KyoDesk" ]'

fresh migrate-share
add_queue "$QUEUE" "$SHARE_URI" No stop-printer "$PASSTHROUGH_PPD"
add_queue Other_Printer 'usb://Example/Other?serial=EXAMPLE456' Yes retry-job "$OTHER_PPD" default
baseline
run install "$QUEUE" "$URI" default
check "share switch exit 0" '[ $RC -eq 0 ]'
check "share switch in place" '[ "$(cat "$CTL/q/$QUEUE.uri")" = "$URI" ] && cmp -s "$R/etc/cups/ppd/$QUEUE.ppd" "$BUNDLED_PPD"'
check "share default is the kyocera" '[ "$(cat "$CTL/default")" = "$QUEUE" ]'
check "share backup ppd identical" 'cmp -s "$(backup_file ppd)" <(printf "%s\n" "$PASSTHROUGH_PPD")'
check "share migration backup values" '[ "$(cat "$(backup_file uri)")" = "$SHARE_URI" ] && [ "$(cat "$(backup_file shared)")" = false ] && [ "$(cat "$(backup_file policy)")" = stop-printer ] && [ "$(cat "$(backup_file default)")" = Other_Printer ]'
check "share receipt" '[ "$(plist_get created)" = false ] && [ "$(plist_get previousURI)" = "$SHARE_URI" ] && [ "$(plist_get previousShared)" = false ] && [ "$(plist_get previousErrorPolicy)" = stop-printer ]'
AFTER_FIRST=$(world)
run install "$QUEUE" "$URI" default
check "share second install keeps world" '[ $RC -eq 0 ] && [ "$(world)" = "$AFTER_FIRST" ]'
check "share second install keeps first backup" 'cmp -s "$(backup_file ppd)" <(printf "%s\n" "$PASSTHROUGH_PPD")'
run install "$QUEUE" "$URI2" default
check "share repair keeps first backup" '[ $RC -eq 0 ] && [ "$(cat "$(backup_file uri)")" = "$SHARE_URI" ]'
: > "$LOG"
run uninstall
check "share undo exit 0" '[ $RC -eq 0 ]'
check "share undo restores ppd" 'cmp -s "$R/etc/cups/ppd/$QUEUE.ppd" <(printf "%s\n" "$PASSTHROUGH_PPD")'
check "share undo restores everything" '[ "$(world)" = "$BASE_WORLD" ]'

fresh migrate-usb
mkdir -p "$R/Library/Printers/KyoDesk/Filter"
printf 'stage1-command-filter\n' > "$R/Library/Printers/KyoDesk/Filter/commandtokyopjl"
add_queue "$QUEUE" "$USB_URI" Yes retry-job "$STAGE1_PPD" default
baseline
run install "$QUEUE" "$URI" default
check "usb switch exit 0" '[ $RC -eq 0 ]'
check "usb sharing ends" '[ "$(cat "$CTL/q/$QUEUE.shared")" = No ]'
check "usb keeps name and default" '[ "$(cat "$CTL/default")" = "$QUEUE" ] && [ ! -e "$(backup_file default)" ]'
check "usb ppd loses command filter" '! grep -q "commandtokyopjl\|cupsCommands" "$R/etc/cups/ppd/$QUEUE.ppd" && grep -q "KyoDesk/Filter/rastertokyo" "$R/etc/cups/ppd/$QUEUE.ppd"'
check "usb old filter stays" '[ "$(cat "$R/Library/Printers/KyoDesk/Filter/commandtokyopjl")" = stage1-command-filter ]'
check "usb backup holds stage 1 ppd" 'cmp -s "$(backup_file ppd)" <(printf "%s\n" "$STAGE1_PPD")'
check "usb backup values" '[ "$(cat "$(backup_file uri)")" = "$USB_URI" ] && [ "$(cat "$(backup_file shared)")" = true ] && [ "$(cat "$(backup_file policy)")" = retry-job ]'
run uninstall
check "usb undo exit 0" '[ $RC -eq 0 ]'
check "usb undo restores usb queue byte for byte" '[ "$(world)" = "$BASE_WORLD" ] && cmp -s "$R/etc/cups/ppd/$QUEUE.ppd" <(printf "%s\n" "$STAGE1_PPD")'
check "usb undo leaves old filter" '[ -f "$R/Library/Printers/KyoDesk/Filter/commandtokyopjl" ] && [ ! -e "$R$FILTER" ]'

fresh no-default
add_queue Other_Printer 'usb://Example/Other?serial=EXAMPLE456' Yes retry-job "$OTHER_PPD" default
run install "$QUEUE" "$URI"
check "without makeDefault no -d" '[ $RC -eq 0 ] && ! calls | grep -q "^lpadmin -d" && [ "$(cat "$CTL/default")" = Other_Printer ]'

fresh hostile-names
baseline
for bad in 'bad name' '../x' 'a;rm -rf /' '-x' '' 'a
b' '$(id)' '`id`' 'a|b' "$(printf 'a%.0s' $(seq 1 130))"; do
  run install "$bad" "$URI"
  check "bad queue rejected: $bad" '[ $RC -eq 3 ]'
  run remove "$bad"
  check "bad queue rejected by remove: $bad" '[ $RC -eq 3 ]'
done
check "hostile names change nothing" '[ "$(world)" = "$BASE_WORLD" ] && [ ! -s "$LOG" ]'

fresh hostile-uris
baseline
for bad in "$URI;reboot" 'socket://card-example.local:9101' 'socket://card-example.local' 'socket://300.1.1.1:9100' 'socket://256.0.0.1:9100' \
  'socket://a_b.local:9100' 'socket://-a.local:9100' 'socket://a-.local:9100' 'socket://example.com:9100' 'socket://card-example.local:09100' \
  'socket://1.2.3:9100' 'socket://.local:9100' 'socket://a.local:9100/x' 'socket://a.local:9100?x=1' 'socket://user@a.local:9100' \
  'ipp://card-example.local/ipp/print' 'usb://Kyocera/FS-1120D' 'file:///etc/passwd' "socket://a.local:9100
socket://b.local:9100" 'socket://$(id).local:9100' '' ; do
  run install "$QUEUE" "$bad"
  check "bad uri rejected: $bad" '[ $RC -eq 4 ]'
done
check "hostile uris change nothing" '[ "$(world)" = "$BASE_WORLD" ] && [ ! -s "$LOG" ]'
for good in socket://card-example.local:9100 socket://192.0.2.10:9100 socket://a.local:9100 socket://255.255.255.255:9100; do
  fresh "good-uri-$good"
  run install "$QUEUE" "$good"
  check "good uri accepted: $good" '[ $RC -eq 0 ]'
done

fresh active-jobs
add_queue "$QUEUE" "$USB_URI" Yes retry-job "$STAGE1_PPD" default
echo "$QUEUE-12 am 1024 Mon" > "$CTL/jobs-$QUEUE"
baseline
run install "$QUEUE" "$URI" default
check "install refused with active jobs" '[ $RC -eq 12 ] && [ "$(world)" = "$BASE_WORLD" ] && ! calls | grep -q "^lpadmin"'
rm "$CTL/jobs-$QUEUE"
run install "$QUEUE" "$URI" default
echo "$QUEUE-13 am 1024 Mon" > "$CTL/jobs-$QUEUE"
AFTER_INSTALL=$(world)
run uninstall
check "uninstall refused with active jobs" '[ $RC -eq 12 ] && [ "$(world)" = "$AFTER_INSTALL" ]'
add_queue Kyocera_FS_1120D-copy 'dnssd://FS-1120D%20%40%20card-example._printer._tcp.local/' No retry-job "$OTHER_PPD"
echo "Kyocera_FS_1120D-copy-1 am 1 Mon" > "$CTL/jobs-Kyocera_FS_1120D-copy"
run remove Kyocera_FS_1120D-copy
check "remove refused with active jobs" '[ $RC -eq 12 ] && [ -e "$CTL/q/Kyocera_FS_1120D-copy.uri" ]'

fresh remove-duplicates
run install "$QUEUE" "$URI" default
add_queue Kyocera_FS_1120D_2 'dnssd://FS-1120D%20%40%20card-example._printer._tcp.local/' No retry-job "$OTHER_PPD"
add_queue Card_ipp 'ipp://card-example.local:631/ipp/print' No retry-job "$OTHER_PPD"
add_queue Other_Printer 'usb://Other/Printer' No retry-job "$OTHER_PPD"
add_queue Ours_Twin "$URI" No retry-job "*cupsFilter: \"application/vnd.cups-raster 50 $FILTER\""
add_queue Unrelated_Share 'ipp://elsewhere.local/printers/Other' No retry-job "$OTHER_PPD"
baseline
run remove Kyocera_FS_1120D_2
check "dnssd duplicate removed" '[ $RC -eq 0 ] && [ ! -e "$CTL/q/Kyocera_FS_1120D_2.uri" ]'
run remove Card_ipp
check "card host duplicate removed" '[ $RC -eq 0 ] && [ ! -e "$CTL/q/Card_ipp.uri" ]'
run remove Other_Printer
check "unrelated usb queue refused" '[ $RC -eq 14 ] && [ -e "$CTL/q/Other_Printer.uri" ]'
run remove Unrelated_Share
check "unrelated ipp queue refused" '[ $RC -eq 14 ] && [ -e "$CTL/q/Unrelated_Share.uri" ]'
run remove Ours_Twin
check "our own queue refused" '[ $RC -eq 14 ] && [ -e "$CTL/q/Ours_Twin.uri" ]'
run remove "$QUEUE"
check "installed queue refused" '[ $RC -eq 14 ] && [ -e "$CTL/q/$QUEUE.uri" ]'
run remove Missing_Queue
check "missing queue exit 5" '[ $RC -eq 5 ]'

fresh signature
add_queue "$QUEUE" "$USB_URI" Yes retry-job "$STAGE1_PPD" default
baseline
touch "$CTL/fail-codesign"
run install "$QUEUE" "$URI" default
check "bad signature exit 13" '[ $RC -eq 13 ] && [ "$(world)" = "$BASE_WORLD" ] && ! calls | grep -q "^lpadmin"'

fresh failing-lpadmin-switch
add_queue "$QUEUE" "$SHARE_URI" No stop-printer "$PASSTHROUGH_PPD"
add_queue Other_Printer 'usb://Example/Other?serial=EXAMPLE456' Yes retry-job "$OTHER_PPD" default
baseline
touch "$CTL/fail-lpadmin"
run install "$QUEUE" "$URI" default
check "failing lpadmin exit 7" '[ $RC -eq 7 ] && [ "$(world)" = "$BASE_WORLD" ]'

fresh failing-enable-switch
add_queue "$QUEUE" "$SHARE_URI" No stop-printer "$PASSTHROUGH_PPD"
add_queue Other_Printer 'usb://Example/Other?serial=EXAMPLE456' Yes retry-job "$OTHER_PPD" default
baseline
touch "$CTL/fail-cupsenable"
run install "$QUEUE" "$URI" default
check "failing enable exit 7" '[ $RC -eq 7 ]'
check "failing enable restores queue, default and files" '[ "$(world)" = "$BASE_WORLD" ] && [ -z "$(ls "$R/tmp")" ]'

fresh failing-enable-create
baseline
touch "$CTL/fail-cupsenable"
run install "$QUEUE" "$URI" default
check "failing create exit 7" '[ $RC -eq 7 ] && [ "$(world)" = "$BASE_WORLD" ] && [ ! -e "$CTL/q/$QUEUE.uri" ]'

fresh payload-missing
rm "$APP/Contents/Helpers/rastertokyo"
run install "$QUEUE" "$URI"
check "payload missing exit 8" '[ $RC -eq 8 ]'

fresh no-version-file
rm "$SETUP/version"
run install "$QUEUE" "$URI"
check "no version file still installs" '[ $RC -eq 0 ] && [ "$(plist_get version)" = 0 ]'

fresh uninstall-without-receipt
run uninstall
check "uninstall without receipt exit 9" '[ $RC -eq 9 ]'

fresh other-queue-installed
run install "$QUEUE" "$URI"
run install Other_Queue "$URI"
check "other queue refused exit 10" '[ $RC -eq 10 ]'

fresh symlink-filter-dir
mkdir -p "$T/elsewhere" "$R/Library/Printers"
ln -s "$T/elsewhere" "$R/Library/Printers/KyoDesk"
run install "$QUEUE" "$URI"
check "symlinked dir exit 6" '[ $RC -eq 6 ] && [ -z "$(ls "$T/elsewhere")" ] && ! calls | grep -q "^lpadmin"'

fresh symlink-receipt
mkdir -p "$R$SUPPORT"
echo precious > "$T/target.plist"
ln -s "$T/target.plist" "$R$SUPPORT/receipt.plist"
run uninstall
check "symlinked receipt exit 6" '[ $RC -eq 6 ] && [ "$(cat "$T/target.plist")" = precious ]'

fresh symlink-backup-file
add_queue "$QUEUE" "$SHARE_URI" No stop-printer "$PASSTHROUGH_PPD"
mkdir -p "$R$SUPPORT/backup"
echo precious > "$T/target.ppd"
ln -s "$T/target.ppd" "$R$SUPPORT/backup/$QUEUE.ppd"
run install "$QUEUE" "$URI"
check "symlinked backup exit 6" '[ $RC -eq 6 ] && [ "$(cat "$T/target.ppd")" = precious ]'

fresh tampered-receipt
run install "$QUEUE" "$URI"
sed 's|<string>/Library/Application Support/KyoDesk/backup</string>|<string>/etc</string>|' "$(RECEIPT_FILE)" > "$T/r.plist"
cp "$T/r.plist" "$(RECEIPT_FILE)"
run uninstall
check "tampered backup path exit 6" '[ $RC -eq 6 ]'
sed 's|<string>Kyocera_FS_1120D</string>|<string>a;b</string>|' "$(RECEIPT_FILE)" > "$T/r.plist"
cp "$T/r.plist" "$(RECEIPT_FILE)"
run uninstall
check "invalid receipt queue exit 3" '[ $RC -eq 3 ]'

fresh switched-without-backup
add_queue "$QUEUE" "$SHARE_URI" No stop-printer "$PASSTHROUGH_PPD"
run install "$QUEUE" "$URI"
rm "$(backup_file ppd)"
run uninstall
check "missing backup exit 11" '[ $RC -eq 11 ] && [ "$(cat "$CTL/q/$QUEUE.uri")" = "$URI" ]'

fresh uninstall-queue-gone
run install "$QUEUE" "$URI"
rm -f "$CTL/q/$QUEUE".* "$CTL/default"
: > "$LOG"
run uninstall
check "queue gone uninstall exit 0" '[ $RC -eq 0 ] && ! calls | grep -q "^lpadmin" && [ ! -e "$R$FILTER" ]'

fresh usage
for args in "" "frobnicate" "install" "install a" "install a b c d" "install $QUEUE $URI nodefault" "uninstall x" "remove" "remove a b"; do
  run $args
  check "usage rejected: $args" '[ $RC -eq 2 ]'
done
OUT=$(/bin/sh "$SETUP/setup.sh" --root "$R" install "$QUEUE" "$URI" 2>&1)
check "root without tools exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --root 2>&1)
check "root without value exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --root rel --tools "$TOOLS" install "$QUEUE" "$URI" 2>&1)
check "relative root exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --root "$R" --tools rel install "$QUEUE" "$URI" 2>&1)
check "relative tools exit 2" '[ $? -eq 2 ]'

CASE=bundled-ppd
GEN=$WORK/ppdc
mkdir -p "$GEN"
LC_ALL=C ppdc -d "$GEN" -l en "$DRV" > /dev/null 2>&1
check "ppdc succeeds" '[ -f "$GEN/kyfs1120.ppd" ]'
check "ppdc output equals bundled ppd" 'cmp -s "$GEN/kyfs1120.ppd" "$BUNDLED_PPD"'
check "cupstestppd passes" 'cupstestppd -I filters "$BUNDLED_PPD" > /dev/null'
check "raster filter points at rastertokyo" 'grep -q "^\*cupsFilter: \"application/vnd.cups-raster 50 $FILTER\"$" "$BUNDLED_PPD"'
check "no command filter or cupsCommands" '! grep -q "commandtokyopjl\|cupsCommands\|cups-command" "$BUNDLED_PPD" "$DRV"'
check "eco option default off" 'grep -q "^\*DefaultKyoEcoPrint: Off$" "$BUNDLED_PPD" && grep -q "^\*KyoEcoPrint On/On" "$BUNDLED_PPD" && grep -q "^\*KyoEcoPrint Off/Off" "$BUNDLED_PPD"'
check "compression mode 2 kept" 'grep -q "cupsCompression 2" "$BUNDLED_PPD"'
check "version matches Info.plist" '[ "$(cat "$BUNDLED_VERSION")" = "$(plutil -extract CFBundleShortVersionString raw "$REPO/app/AppResources/Info.plist")" ]'

CASE=static
check "sh -n" 'sh -n "$SCRIPT"'
check "no eval in setup" '! grep -q "eval" "$SCRIPT"'
check "no comments in setup" '! grep -n "^[[:space:]]*#" "$SCRIPT" | grep -v "^1:#!"'
check "no comments in drv" '! grep -n "^[[:space:]]*//\|^[[:space:]]*#[^i]" "$DRV"'
check "no comments in test" '! grep -n "^[[:space:]]*#" "$0" | grep -v "^1:#!"'
if command -v shellcheck > /dev/null 2>&1; then
  check "shellcheck" 'shellcheck -s sh "$SCRIPT"'
fi

echo "setup.sh tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
