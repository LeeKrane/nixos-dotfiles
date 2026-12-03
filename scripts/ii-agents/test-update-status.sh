#!/usr/bin/env bash
# Usage: bash test-update-status.sh [<ii root>]   (default: the krane clone)
set -euo pipefail
ii=${1:-$HOME/src/dots-hyprland/dots/.config/quickshell/ii}
script="$ii/scripts/dotfiles/update-status.sh"
work=$(mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -rf "$work"' EXIT
fail=0
check() {
    if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected [$2], got [$3]"; fail=1; fi
}

mkdir -p "$work/bin" "$work/fix"
# curl stub: answers from $FIX/<path>.json; $FIX/fail makes every call exit 22, $FIX/<path>.fail that call only.
command cat > "$work/bin/curl" <<'EOF'
#!/usr/bin/env bash
[[ -e $FIX/fail ]] && exit 22
url=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --max-time) shift 2 ;;
        -*) shift ;;
        *) url=$1; shift ;;
    esac
done
key=$(printf '%s' "${url#https://api.test}" | tr -c 'A-Za-z0-9' _)
[[ -e $FIX/$key.fail ]] && exit 22
if [[ -f $FIX/$key.json ]]; then command cat "$FIX/$key.json"; else echo '[]'; fi
EOF
chmod +x "$work/bin/curl"

fx() { printf '%s' "$2" > "$work/fix/$(printf '%s' "$1" | tr -c 'A-Za-z0-9' _).json"; }
reset() { rm -rf "$work/fix"; mkdir -p "$work/fix"; }
run() {
    status=0
    out=$(env PATH="$work/bin:$PATH" FIX="$work/fix" REPO=a/b API_URL=https://api.test bash "$script" 2>/dev/null) || status=$?
}
PULLS="/repos/a/b/pulls?state=open&per_page=100"
ISSUES="/repos/a/b/issues?labels=server-upgrade&state=open&per_page=100"
comments() { printf '/repos/a/b/issues/%s/comments?per_page=100' "$1"; }
pr() { jq -nc --argjson n "$1" --arg t "$2" --arg r "$3" --arg b "$4" \
    '{number: $n, title: $t, html_url: "https://gh/pr/\($n)", head: {ref: $b, repo: {full_name: $r}}}'; }
issue() { jq -nc --argjson n "$1" '{number: $n, html_url: "https://gh/issues/\($n)"}'; }
marker() { jq -nc --arg b "<!-- server-upgrade host=$1 sha=$2 status=$3 -->" --arg t "$4" '{body: $b, created_at: $t}'; }

reset
fx "$PULLS" "[$(pr 1 'flake update' a/b ci/flake-update-servers),$(pr 2 '[gate failing] flake update' a/b ci/flake-update-desktops),$(pr 3 'bump' a/b dependabot/github_actions/x),$(pr 4 'x' other/b ci/flake-update-servers),$(pr 5 'x' a/b ci/flake-update-servers-staging),$(pr 6 'x' a/b feature)]"
run
check "lane and dependabot PRs kept, others dropped" "servers desktops dependabot" "$(jq -r '[.prs[].lane] | join(" ")' <<<"$out")"
check "only the [gate failing] desktops PR is critical" "false true false" "$(jq -r '[.prs[].gateFailing] | join(" ")' <<<"$out")"
check "PR carries number and url" "1 https://gh/pr/1" "$(jq -r '.prs[0] | "\(.number) \(.url)"' <<<"$out")"

reset
fx "$ISSUES" "[$(issue 1),$(issue 2),$(issue 3),$(issue 4),$(jq -nc '{number: 9, html_url: "https://gh/pull/9", pull_request: {}}')]"
fx "$(comments 1)" "[$(marker tarronax s1 failed 2026-01-01T00:00:00Z)]"
fx "$(comments 2)" "[$(marker tarronax s2 recovered 2026-01-02T00:00:00Z)]"
fx "$(comments 3)" "[$(marker taragarmr s3 failed 2026-01-03T00:00:00Z)]"
fx "$(comments 4)" "[$(marker taragarmr s4 failed 2026-01-04T00:00:00Z)]"
fx "$(comments 9)" "[$(marker tarpr s9 failed 2026-01-09T00:00:00Z)]"
run
check "no PRs" "[]" "$(jq -c .prs <<<"$out")"
check "recovered host hidden, twice-failing host shown once with newest SHA and issue; PR entry ignored" \
    '[{"host":"taragarmr","sha":"s4","issueUrl":"https://gh/issues/4"}]' "$(jq -c .failing <<<"$out")"

reset
touch "$work/fix/fail"
run
check "curl failure exits non-zero" true "$([[ $status -ne 0 ]] && echo true || echo false)"
check "curl failure leaves stdout empty" "" "$out"

reset
fx "$ISSUES" "[$(issue 1),$(issue 2)]"
fx "$(comments 2)" "[$(marker tarronax s2 failed 2026-01-02T00:00:00Z)]"
touch "$work/fix/$(printf '%s' "$(comments 1)" | tr -c 'A-Za-z0-9' _).fail"
run
check "failed comments call for one issue exits non-zero" true "$([[ $status -ne 0 ]] && echo true || echo false)"
check "failed comments call for one issue leaves stdout empty" "" "$out"

reset
fx "$PULLS" '{}'
run
check "non-array body exits non-zero" true "$([[ $status -ne 0 ]] && echo true || echo false)"
check "non-array body leaves stdout empty" "" "$out"

reset
run
check "empty responses print empty lists" '{"prs":[],"failing":[]}' "$out"

exit $fail
