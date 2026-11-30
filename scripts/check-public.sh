#!/bin/sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

status=0
report() {
    printf '%s\n' "$1"
    status=1
}

files=$(find . \( -path ./.git -o -path ./third_party -o -path ./build -o -path ./dist -o -path './.build*' -o -path './app/.build' -o -path ./app/build -o -path './app/.swiftpm' -o -path ./.swiftpm \) -prune -o -type f -print | sort)
text_files=""
for f in $files; do
    case "$f" in
        ./LICENSE|./scripts/check-public.sh) continue ;;
    esac
    if grep -Iq . "$f" 2>/dev/null; then
        text_files="$text_files $f"
    fi
done

scan_flag() {
    label=$1
    pattern=$2
    allowed=${3:-'^$'}
    hits=0
    for f in $text_files; do
        found=$(grep -nEi -- "$pattern" "$f" 2>/dev/null | grep -Eiv -- "$allowed" || true)
        if [ -n "$found" ]; then
            printf '%s\n' "$found" | sed "s|^|$label: $f:|"
            hits=1
        fi
    done
    [ "$hits" -eq 0 ] || status=1
}

scan_flag "home path" '/(Users|home)/[A-Za-z0-9._-]+'
scan_flag "ipv4 literal" '(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9]|$)' '192\.0\.2\.|1\.2\.3\.4|1\.3\.6\.1|25\.3\.[0-9]|43\.[0-9]+\.|5\.1\.[12]\.1|999\.1\.1\.1|300\.1\.1\.1|256\.0\.0\.1|255\.255\.255\.255'
scan_flag "e-mail" '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' 'user@a\.local'
scan_flag "local hostname" '[A-Za-z0-9-]+\.local([^A-Za-z0-9]|$)' '(card-example|host-example|other-example|mac-example|example|card|printer|other|name|host|elsewhere|tcp|-?[a-z]-?|-[a-z]+)\.local'
scan_flag "serial value" 'serial=[A-Za-z0-9]+' 'serial=EXAMPLE[0-9]+([^A-Za-z0-9]|$)'

if [ -n "${CHECK_PUBLIC_DENYLIST:-}" ] && [ -f "$CHECK_PUBLIC_DENYLIST" ]; then
    for f in $text_files; do
        if grep -nFi -f "$CHECK_PUBLIC_DENYLIST" -- "$f" >/dev/null 2>&1; then
            grep -nFi -f "$CHECK_PUBLIC_DENYLIST" -- "$f" | sed "s|^|denylist: $f:|"
            status=1
        fi
    done
fi

for f in $text_files; do
    case "$f" in
        *.swift|*.c|*.cc|*.cpp|*.h|*.hpp|*.m|*.mm)
            hits=$(awk '
                /^[[:space:]]*\/\/[[:space:]]*(swift-tools-version|swiftlint|swift-format)/ { next }
                /^[[:space:]]*\/\// { print FILENAME ":" FNR ": " $0; next }
                /^[[:space:]]*\/\*/ { print FILENAME ":" FNR ": " $0; next }
                { line = $0; gsub(/"([^"\\]|\\.)*"/, "\"\"", line); if (line ~ /\/\/[^\n]*/ && line !~ /:\/\//) print FILENAME ":" FNR ": " $0 }
            ' "$f") || true
            if [ -n "$hits" ]; then
                printf 'code comment: %s\n' "$hits"
                status=1
            fi
            ;;
        *.sh)
            hits=$(awk '
                FNR == 1 && /^#!/ { next }
                /^[[:space:]]*#[[:space:]]*(shellcheck|lint|shfmt)/ { next }
                /^[[:space:]]*#/ { print FILENAME ":" FNR ": " $0 }
            ' "$f") || true
            if [ -n "$hits" ]; then
                printf 'code comment: %s\n' "$hits"
                status=1
            fi
            ;;
    esac
done

if [ "$status" -eq 0 ]; then
    echo "check-public: ok"
fi
exit "$status"
