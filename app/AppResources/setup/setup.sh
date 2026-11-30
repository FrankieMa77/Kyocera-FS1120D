#!/bin/sh
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 022

ROOT=""
TOOLS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "kyodesk-setup: usage" >&2; exit 2; }; ROOT=$2; shift 2 ;;
    --tools) [ $# -ge 2 ] || { echo "kyodesk-setup: usage" >&2; exit 2; }; TOOLS=$2; shift 2 ;;
    *) break ;;
  esac
done

die() {
  code=$1
  shift
  printf 'kyodesk-setup: %s\n' "$*" >&2
  exit "$code"
}

if [ -n "$ROOT" ] || [ -n "$TOOLS" ]; then
  [ -n "$ROOT" ] && [ -n "$TOOLS" ] || die 2 "--root and --tools go together"
  case "$ROOT" in /*) ;; *) die 2 "--root must be absolute" ;; esac
  case "$TOOLS" in /*) ;; *) die 2 "--tools must be absolute" ;; esac
  LPADMIN=$TOOLS/lpadmin
  LPSTAT=$TOOLS/lpstat
  CUPSENABLE=$TOOLS/cupsenable
  CUPSACCEPT=$TOOLS/cupsaccept
  XATTR=$TOOLS/xattr
  CODESIGN=$TOOLS/codesign
  OWNER=""
else
  LPADMIN=/usr/sbin/lpadmin
  LPSTAT=/usr/bin/lpstat
  CUPSENABLE=/usr/sbin/cupsenable
  CUPSACCEPT=/usr/sbin/cupsaccept
  XATTR=/usr/bin/xattr
  CODESIGN=/usr/bin/codesign
  OWNER="-o root -g wheel"
fi

HERE=$(cd "$(dirname "$0")" && pwd -P)
APP_CONTENTS=$(cd "$HERE/../.." && pwd -P)

DEFAULT_QUEUE=Kyocera_FS_1120D
BASE=/Library/Printers/KyoDesk
FILTER_DIR=$BASE/Filter
FILTER=$FILTER_DIR/rastertokyo
SUPPORT=/Library/Application\ Support/KyoDesk
BACKUP_DIR=$SUPPORT/backup
RECEIPT=$SUPPORT/receipt.plist
PRINTERS_CONF=/etc/cups/printers.conf
PPD_DIR=/etc/cups/ppd

SRC_FILTER=$APP_CONTENTS/Helpers/rastertokyo
SRC_PPD=$HERE/kyfs1120.ppd
SRC_VERSION=$HERE/version

act() { printf '%s%s' "$ROOT" "$1"; }

STASH=""
ARMED=0
SWITCHED=0
CREATED=0
DEFAULT_CHANGED=0
QUEUE=""
COUNTER=0
PRIOR_DEFAULT=""

valid_queue() {
  case "$1" in *'
'*) return 1 ;; esac
  printf '%s' "$1" | /usr/bin/grep -Eq '^[A-Za-z0-9_][A-Za-z0-9_.-]{0,126}$'
}

valid_uri() {
  case "$1" in *'
'*) return 1 ;; esac
  printf '%s' "$1" | /usr/bin/grep -Eq '^socket://(([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.local)|([0-9]{1,3}\.){3}[0-9]{1,3}):9100$' || return 1
  host=${1#socket://}
  host=${host%:9100}
  case "$host" in
    *.local) return 0 ;;
  esac
  printf '%s\n' "$host" | /usr/bin/awk -F. '{ for (i = 1; i <= NF; i++) if ($i + 0 > 255) exit 1 }'
}

valid_stored_uri() {
  case "$1" in *'
'*) return 1 ;; esac
  printf '%s' "$1" | /usr/bin/grep -Eq '^[A-Za-z][A-Za-z0-9+.-]*:[^[:space:]]+$'
}

track_file() {
  tracked=$1
  if [ -e "$tracked" ]; then
    COUNTER=$((COUNTER + 1))
    cp -p "$tracked" "$STASH/old.$COUNTER"
    printf '%s\t%s\n' "$COUNTER" "$tracked" >> "$STASH/map"
  else
    printf '%s\n' "$tracked" >> "$STASH/new"
  fi
}

make_dir() {
  if [ ! -d "$1" ]; then
    make_dir "$(dirname "$1")"
    mkdir "$1"
    printf '%s\n' "$1" >> "$STASH/dirs"
  fi
}

restore_queue() {
  "$LPADMIN" -p "$QUEUE" -v "$1" -P "$2" -o "printer-is-shared=$3" -o "printer-error-policy=$4"
}

rollback() {
  if [ "$CREATED" = 1 ]; then
    "$LPADMIN" -x "$QUEUE" || true
  fi
  if [ "$SWITCHED" = 1 ] && [ -f "$STASH/prior.ppd" ]; then
    restore_queue "$(cat "$STASH/prior.uri")" "$STASH/prior.ppd" "$(cat "$STASH/prior.shared")" "$(cat "$STASH/prior.policy")" || true
  fi
  if [ "$DEFAULT_CHANGED" = 1 ] && [ -n "$PRIOR_DEFAULT" ]; then
    "$LPADMIN" -d "$PRIOR_DEFAULT" || true
  fi
  if [ -f "$STASH/map" ]; then
    while IFS="$(printf '\t')" read -r number path; do
      cp -p "$STASH/old.$number" "$path"
    done < "$STASH/map"
  fi
  if [ -f "$STASH/new" ]; then
    while IFS= read -r path; do
      rm -f "$path"
    done < "$STASH/new"
  fi
  if [ -f "$STASH/dirs" ]; then
    tail -r "$STASH/dirs" | while IFS= read -r path; do
      rmdir "$path" 2>/dev/null || true
    done
  fi
}

finish() {
  status=$?
  if [ "$ARMED" = 1 ] && [ "$status" -ne 0 ]; then
    ARMED=0
    rollback
  fi
  if [ -n "$STASH" ]; then
    rm -rf "$STASH"
  fi
}
trap finish EXIT

receipt_value() {
  /usr/bin/sed -n "s|^<key>$1</key><string>\(.*\)</string>\$|\1|p" "$2" | /usr/bin/head -n 1
}

receipt_created() {
  /usr/bin/grep -q '^<key>created</key><true/>$' "$1"
}

xml_escape() {
  printf '%s' "$1" | /usr/bin/sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

reject_link() {
  if [ -L "$(act "$1")" ]; then
    die 6 "refusing symlinked path $1"
  fi
}

check_links() {
  reject_link "$BASE"
  reject_link "$FILTER_DIR"
  reject_link "$FILTER"
  reject_link "$SUPPORT"
  reject_link "$BACKUP_DIR"
  reject_link "$RECEIPT"
  if [ -n "$QUEUE" ]; then
    for suffix in ppd uri shared policy default; do
      reject_link "$BACKUP_DIR/$QUEUE.$suffix"
    done
  fi
}

printer_attr() {
  conf=$(act "$PRINTERS_CONF")
  [ -f "$conf" ] || return 0
  /usr/bin/awk -v q="$1" -v k="$2" '
    $1 == "<Printer" || $1 == "<DefaultPrinter" { name = $2; sub(/>$/, "", name); inq = (name == q); next }
    $1 == "</Printer>" { inq = 0; next }
    inq && $1 == k { sub(/^[^ ]+ +/, ""); print; exit }
  ' "$conf"
}

queue_exists() {
  "$LPSTAT" -p "$1" > /dev/null 2>&1
}

require_idle() {
  if [ -n "$("$LPSTAT" -o "$1" 2> /dev/null)" ]; then
    die 12 "the queue has active jobs"
  fi
}

current_default() {
  "$LPSTAT" -d 2> /dev/null | /usr/bin/sed -n 's/^system default destination: //p' | /usr/bin/head -n 1
}

write_value() {
  printf '%s\n' "$2" > "$1"
}

cmd_install() {
  QUEUE=${1:-}
  uri=${2:-}
  make_default=0
  if [ $# -eq 3 ]; then
    [ "$3" = default ] || die 2 "usage: install QUEUE URI [default]"
    make_default=1
  fi
  valid_queue "$QUEUE" || die 3 "invalid queue name"
  valid_uri "$uri" || die 4 "invalid device URI"
  [ -f "$SRC_FILTER" ] && [ -f "$SRC_PPD" ] || die 8 "payload missing"
  check_links

  version=0
  if [ -f "$SRC_VERSION" ]; then
    version=$(/usr/bin/head -n 1 "$SRC_VERSION")
  fi
  printf '%s' "$version" | /usr/bin/grep -Eq '^[0-9A-Za-z.+-]+$' || version=0

  receipt_path=$(act "$RECEIPT")
  created=false
  have_receipt=0
  if [ -f "$receipt_path" ]; then
    have_receipt=1
    prior_queue=$(receipt_value queueName "$receipt_path")
    [ "$prior_queue" = "$QUEUE" ] || die 10 "installed for another queue, uninstall first"
    if receipt_created "$receipt_path"; then
      created=true
    fi
  fi

  if queue_exists "$QUEUE"; then
    exists=1
    require_idle "$QUEUE"
  else
    exists=0
    if [ "$have_receipt" = 0 ]; then
      created=true
    fi
  fi

  STASH=$(mktemp -d "$ROOT/tmp/kyodesk-setup.XXXXXX")
  ARMED=1

  cp "$SRC_FILTER" "$STASH/filter"
  "$CODESIGN" --verify --strict "$STASH/filter" > /dev/null 2>&1 || die 13 "filter signature is not valid"

  PRIOR_DEFAULT=$(current_default)

  if [ "$exists" = 1 ]; then
    current_ppd=$(act "$PPD_DIR/$QUEUE.ppd")
    [ -f "$current_ppd" ] || die 7 "cannot read the queue's PPD"
    prior_uri=$(printer_attr "$QUEUE" DeviceURI)
    valid_stored_uri "$prior_uri" || die 7 "cannot read the queue's device URI"
    prior_shared=true
    [ "$(printer_attr "$QUEUE" Shared)" != No ] || prior_shared=false
    prior_policy=$(printer_attr "$QUEUE" ErrorPolicy)
    [ -n "$prior_policy" ] || prior_policy=stop-printer
    cp -p "$current_ppd" "$STASH/prior.ppd"
    write_value "$STASH/prior.uri" "$prior_uri"
    write_value "$STASH/prior.shared" "$prior_shared"
    write_value "$STASH/prior.policy" "$prior_policy"
  fi

  make_dir "$(act "$FILTER_DIR")"
  make_dir "$(act "$BACKUP_DIR")"

  if [ "$have_receipt" = 0 ] && [ "$exists" = 1 ]; then
    backup_ppd=$(act "$BACKUP_DIR/$QUEUE.ppd")
    track_file "$backup_ppd"
    /usr/bin/install $OWNER -m 644 "$current_ppd" "$backup_ppd"
    for suffix in uri shared policy; do
      track_file "$(act "$BACKUP_DIR/$QUEUE.$suffix")"
      write_value "$(act "$BACKUP_DIR/$QUEUE.$suffix")" "$(cat "$STASH/prior.$suffix")"
    done
    if [ "$make_default" = 1 ] && [ -n "$PRIOR_DEFAULT" ] && [ "$PRIOR_DEFAULT" != "$QUEUE" ]; then
      track_file "$(act "$BACKUP_DIR/$QUEUE.default")"
      write_value "$(act "$BACKUP_DIR/$QUEUE.default")" "$PRIOR_DEFAULT"
    fi
  elif [ "$have_receipt" = 0 ] && [ "$make_default" = 1 ] && [ -n "$PRIOR_DEFAULT" ] && [ "$PRIOR_DEFAULT" != "$QUEUE" ]; then
    track_file "$(act "$BACKUP_DIR/$QUEUE.default")"
    write_value "$(act "$BACKUP_DIR/$QUEUE.default")" "$PRIOR_DEFAULT"
  fi

  track_file "$(act "$FILTER")"
  /usr/bin/install $OWNER -m 755 "$STASH/filter" "$(act "$FILTER")"
  "$XATTR" -d com.apple.quarantine "$(act "$FILTER")" 2> /dev/null || true

  if [ "$exists" = 1 ]; then
    SWITCHED=1
  else
    CREATED=1
  fi
  "$LPADMIN" -p "$QUEUE" -E -v "$uri" -P "$SRC_PPD" -o printer-is-shared=false -o printer-error-policy=retry-job || die 7 "lpadmin failed"
  "$CUPSENABLE" "$QUEUE" || die 7 "cupsenable failed"
  "$CUPSACCEPT" "$QUEUE" || die 7 "cupsaccept failed"
  if [ "$make_default" = 1 ]; then
    DEFAULT_CHANGED=1
    "$LPADMIN" -d "$QUEUE" || die 7 "lpadmin failed"
  fi

  make_dir "$(act "$SUPPORT")"
  track_file "$receipt_path"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>'
    printf '%s\n' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    printf '%s\n' '<plist version="1.0">' '<dict>'
    printf '<key>version</key><string>%s</string>\n' "$version"
    printf '<key>queueName</key><string>%s</string>\n' "$QUEUE"
    printf '<key>created</key><%s/>\n' "$created"
    printf '<key>backupPath</key><string>%s</string>\n' "$BACKUP_DIR"
    if [ "$created" = false ] && [ -f "$(act "$BACKUP_DIR/$QUEUE.uri")" ]; then
      printf '<key>previousURI</key><string>%s</string>\n' "$(xml_escape "$(cat "$(act "$BACKUP_DIR/$QUEUE.uri")")")"
      printf '<key>previousShared</key><%s/>\n' "$(cat "$(act "$BACKUP_DIR/$QUEUE.shared")")"
      printf '<key>previousErrorPolicy</key><string>%s</string>\n' "$(xml_escape "$(cat "$(act "$BACKUP_DIR/$QUEUE.policy")")")"
    fi
    printf '%s\n' '</dict>' '</plist>'
  } > "$receipt_path"

  ARMED=0
  echo "installed"
}

cmd_uninstall() {
  receipt_path=$(act "$RECEIPT")
  check_links
  [ -f "$receipt_path" ] || die 9 "nothing is installed"
  QUEUE=$(receipt_value queueName "$receipt_path")
  valid_queue "$QUEUE" || die 3 "invalid queue name in receipt"
  check_links
  backup=$(receipt_value backupPath "$receipt_path")
  [ "$backup" = "$BACKUP_DIR" ] || die 6 "receipt lists an unexpected backup path"

  if queue_exists "$QUEUE"; then
    require_idle "$QUEUE"
    if receipt_created "$receipt_path"; then
      "$LPADMIN" -x "$QUEUE" || die 7 "lpadmin failed"
    else
      for suffix in ppd uri shared policy; do
        [ -f "$(act "$BACKUP_DIR/$QUEUE.$suffix")" ] || die 11 "previous queue backup is missing"
      done
      stored_uri=$(cat "$(act "$BACKUP_DIR/$QUEUE.uri")")
      valid_stored_uri "$stored_uri" || die 11 "previous device URI is invalid"
      stored_shared=$(cat "$(act "$BACKUP_DIR/$QUEUE.shared")")
      stored_policy=$(cat "$(act "$BACKUP_DIR/$QUEUE.policy")")
      case "$stored_shared" in true | false) ;; *) die 11 "previous sharing value is invalid" ;; esac
      printf '%s' "$stored_policy" | /usr/bin/grep -Eq '^[a-z-]+$' || die 11 "previous error policy is invalid"
      restore_queue "$stored_uri" "$(act "$BACKUP_DIR/$QUEUE.ppd")" "$stored_shared" "$stored_policy" || die 7 "lpadmin failed"
    fi
    default_file=$(act "$BACKUP_DIR/$QUEUE.default")
    if [ -f "$default_file" ]; then
      previous_default=$(cat "$default_file")
      if valid_queue "$previous_default" && queue_exists "$previous_default"; then
        "$LPADMIN" -d "$previous_default" || die 7 "lpadmin failed"
      fi
    fi
  fi

  rm -f "$(act "$FILTER")"
  for suffix in ppd uri shared policy default; do
    rm -f "$(act "$BACKUP_DIR/$QUEUE.$suffix")"
  done
  rm -f "$receipt_path"
  rmdir "$(act "$BACKUP_DIR")" "$(act "$SUPPORT")" "$(act "$FILTER_DIR")" "$(act "$BASE")" 2> /dev/null || true
  echo "uninstalled"
}

cmd_remove() {
  QUEUE=${1:-}
  valid_queue "$QUEUE" || die 3 "invalid queue name"
  queue_exists "$QUEUE" || die 5 "no such queue"
  [ "$QUEUE" != "$DEFAULT_QUEUE" ] || die 14 "not a duplicate queue"
  receipt_path=$(act "$RECEIPT")
  card_host=""
  if [ -f "$receipt_path" ]; then
    installed=$(receipt_value queueName "$receipt_path")
    [ "$installed" != "$QUEUE" ] || die 14 "not a duplicate queue"
    installed_uri=$(printer_attr "$installed" DeviceURI)
    case "$installed_uri" in
      socket://*) card_host=${installed_uri#socket://}; card_host=${card_host%%:*} ;;
    esac
  fi
  uri=$(printer_attr "$QUEUE" DeviceURI)
  valid_stored_uri "$uri" || die 14 "not a duplicate queue"
  lowered=$(printf '%s' "$uri" | /usr/bin/tr '[:upper:]' '[:lower:]')
  matches=0
  case "$lowered" in *fs-1120d* | *fs_1120d* | *fs%2d1120d*) matches=1 ;; esac
  if [ -n "$card_host" ]; then
    lowered_host=$(printf '%s' "$card_host" | /usr/bin/tr '[:upper:]' '[:lower:]')
    case "$lowered" in *"$lowered_host"*) matches=1 ;; esac
  fi
  [ "$matches" = 1 ] || die 14 "not a duplicate queue"
  ppd=$(act "$PPD_DIR/$QUEUE.ppd")
  if [ -f "$ppd" ] && /usr/bin/grep -q "$FILTER" "$ppd"; then
    die 14 "not a duplicate queue"
  fi
  require_idle "$QUEUE"
  "$LPADMIN" -x "$QUEUE" || die 7 "lpadmin failed"
  echo "removed"
}

[ $# -ge 1 ] || die 2 "usage: setup.sh [--root DIR --tools DIR] install QUEUE URI [default] | uninstall | remove QUEUE"
mode=$1
shift
case "$mode" in
  install) [ $# -ge 2 ] && [ $# -le 3 ] || die 2 "usage: install QUEUE URI [default]"; cmd_install "$@" ;;
  uninstall) [ $# -eq 0 ] || die 2 "usage: uninstall"; cmd_uninstall ;;
  remove) [ $# -eq 1 ] || die 2 "usage: remove QUEUE"; cmd_remove "$@" ;;
  *) die 2 "unknown command" ;;
esac
