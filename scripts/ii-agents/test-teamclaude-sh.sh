#!/usr/bin/env bash
# Usage: bash test-teamclaude-sh.sh [<ii root>]   (default: the krane clone)
set -euo pipefail
ii=${1:-$HOME/src/dots-hyprland/dots/.config/quickshell/ii}
script="$ii/scripts/claude/teamclaude.sh"
work=$(mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -rf "$work"' EXIT
fail=0
check() {
    if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected [$2], got [$3]"; fail=1; fi
}

mkdir -p "$work/bin" "$work/tools"
for t in jq bash timeout mktemp rm cat; do ln -s "$(command -v "$t")" "$work/tools/$t"; done
base_path="$work/tools"
run() { PATH="$work/bin:$base_path" bash "$script"; }
rc_of() { set +e; run >/dev/null 2>&1; rc=$?; set -e; echo "$rc"; }

command cat > "$work/bin/teamclaude" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
    "status --json") echo '{"currentAccount":"a","accounts":[{"name":"a"},{"name":"b"}]}' ;;
    "status --color=always") printf '> a (oauth, prio 0) ok\n  5h 10%%\n\n  b (oauth, prio 1) ok\n  5h 20%%\n' ;;
    *) exit 9 ;;
esac
FAKE
chmod +x "$work/bin/teamclaude"

out=$(run)
check "success lists both accounts" 2 "$(jq '.status.accounts | length' <<<"$out")"
check "success carries the status text" "true" "$(jq '.text | contains("5h 20%")' <<<"$out")"

printf '#!/usr/bin/env bash\necho "Cannot connect to localhost:3456" >&2\nexit 1\n' > "$work/bin/teamclaude"
check "failing status exits 1" 1 "$(rc_of)"
set +e; out=$(run 2>/dev/null); set -e
check "failing status passes the CLI text through" "Cannot connect to localhost:3456" "$out"

printf '#!/usr/bin/env bash\necho "did not answer status within 5s"\nexit 1\n' > "$work/bin/teamclaude"
set +e; out=$(run 2>/dev/null); set -e
check "timeout message passes through" "did not answer status within 5s" "$out"

printf '#!/usr/bin/env bash\necho "{\\"error\\":\\"x\\"}"\n' > "$work/bin/teamclaude"
check "error object with exit 0 exits 1" 1 "$(rc_of)"

rm "$work/bin/teamclaude"
check "missing teamclaude exits 3" 3 "$(rc_of)"

exit "$fail"
