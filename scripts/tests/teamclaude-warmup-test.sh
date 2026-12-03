#!/usr/bin/env bash
# Run: nix shell nixpkgs#curl nixpkgs#jq nixpkgs#gawk --command bash scripts/tests/teamclaude-warmup-test.sh
# shellcheck disable=SC2030,SC2031 # scenarios run in isolated subshells
set -euo pipefail

SCRIPT="$(dirname "$(readlink -f "$0")")/../teamclaude-warmup.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0

check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

ms() { awk -v m="$1" 'BEGIN { printf "%d", m * 60000 + 0.5 }'; }

reb() {
    local me=$1 mets=$2 arr='[]' o
    shift 2
    for o in "$@"; do
        arr=$(jq -c --arg n "${o%%:*}" --argjson t "$(ms "${o#*:}")" '. + [{name: $n, ts: $t}]' <<<"$arr")
    done
    jq -nc --arg n "$me" --argjson t "$(ms "$mets")" --argjson o "$arr" '{others: $o, me: {name: $n, ts: $t}}' | bash "$SCRIPT" rebalance
}
field_is() { [ "$(jq -r ".$1" <<<"$out")" = "$2" ]; }
delay_is() { field_is delayMs "$(ms "$1")"; }
wait_is() { field_is waitMs "$(ms "$1")"; }

plc() {
    local now=$1 phases=$2 unseeded=$3
    jq -nc --argjson now "$(ms "$now")" --argjson ph "$(jq -c 'map(. * 60000)' <<<"$phases")" --argjson u "$unseeded" \
        '{nowMs: $now, phases: $ph, unseeded: $u}' | bash "$SCRIPT" place
}
placed_is() { [ "$(jq -r ".$1" <<<"$out")" = "$(ms "$2")" ]; }

out=$(reb a 0); check 'n=1: no wait' wait_is 0
out=$(reb a0 0 a1:100 a2:200); check 'even three: no wait' wait_is 0
out=$(reb b 0 a:0); check 'clump yield: delay' delay_is 150; check 'clump yield: wait' wait_is 37.5
out=$(reb a 0 b:0); check 'clump first: no wait' wait_is 0
out=$(reb a0 6 a1:0); check 'near pair yield: delay' delay_is 144; check 'near pair yield: wait' wait_is 37.5
out=$(reb a1 0 a0:6); check 'near pair first: no wait' wait_is 0
out=$(reb b 20 a:0); check 'pair 20 apart: delay' delay_is 130; check 'pair 20 apart: wait' wait_is 37.5
out=$(reb b 0 a:10.001); check 'just over width, b first: no wait' wait_is 0
out=$(reb a 10.001 b:0); check 'just over width, a yields: wait' wait_is 37.5
out=$(reb a 299 b:1); check 'wrap first: no wait' wait_is 0
out=$(reb b 1 a:299); check 'wrap yield: delay' delay_is 148; check 'wrap yield: wait' wait_is 37.5
out=$(reb b 0 a:10 c:150 d:225); check 'four yield: delay' delay_is 85; check 'four yield: wait' wait_is 18.75
out=$(reb a 10 b:0 c:150 d:225); check 'four first: no wait' wait_is 0
out=$(reb d 0 a:0 b:100 c:200); check 'one ahead: delay' delay_is 75; check 'one ahead: wait' wait_is 18.75
out=$(reb a 0 b:0 c:0 d:0 e:0 f:0 g:0 h:0); check 'eight identical, first: no wait' wait_is 0
out=$(reb h 0 a:0 b:0 c:0 d:0 e:0 f:0 g:0); check 'eight identical, last: n' field_is n 8

out=$(plc 0 '[]' '["c","a","b"]')
check 'place empty: a' placed_is a 0; check 'place empty: b' placed_is b 100; check 'place empty: c' placed_is c 200
out=$(plc 10 '[0,100,200]' '["x"]'); check 'place midpoint' placed_is x 50
out=$(plc 60 '[0,100,200]' '["x"]'); check 'place next cycle' placed_is x 350
out=$(plc 0 '[0,0,100]' '["x"]'); check 'place into gap after identical phases' placed_is x 200
out=$(plc 0 '[0,100]' '["x","y"]'); check 'place two: x in largest gap' placed_is x 200; check 'place two: y in lowest equal gap' placed_is y 50

status=0
bash "$SCRIPT" nonsense >/dev/null 2>&1 || status=$?
check 'unknown subcommand: exit 2' [ "$status" -eq 2 ]

NOW=1796256000000
HOUR=3600000
BIN="$WORK/bin"
mkdir -p "$BIN"
cat >"$BIN/teamclaude" <<'EOF'
#!/usr/bin/env bash
[ -z "${STUB_STATUS_EXIT:-}" ] || exit "$STUB_STATUS_EXIT"
if [ -n "${STUB_STATUS_RAW:-}" ]; then printf '%s' "$STUB_STATUS_RAW"; else
    [ ! -f "$LOG_DIR/slept" ] || [ -z "${STUB_STATUS_FAIL_AFTER_SLEEP:-}" ] || exit 1
    jq -c --argjson now "$(cat "$WARMUP_CLOCK_FILE")" '(.accounts[].quota.unified5hReset) |= (if . != null and . <= $now then null else . end)' "$LOG_DIR/status.json"
fi
EOF
cat >"$BIN/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$*" "$ANTHROPIC_BASE_URL" "$ANTHROPIC_API_KEY" >>"$LOG_DIR/claude"
cat >/dev/null
pin=${ANTHROPIC_BASE_URL##*/tc-acct/}
name=$(jq -rn --arg p "$pin" '$p | @urid')
now=$(cat "$WARMUP_CLOCK_FILE")
raw=$(jq -r --arg n "$name" '.accounts[] | select(.name == $n) | .quota.unified5hReset // 0' "$LOG_DIR/status.json")
[ "$raw" -le "$now" ] || echo "$now $name" >>"$LOG_DIR/early"
echo "$now $name" >>"$LOG_DIR/times"
reset=$(( now + 18000000 ))
[ -z "${STUB_ROUND:-}" ] || reset=$(( (reset + STUB_ROUND - 1) / STUB_ROUND * STUB_ROUND ))
[ -n "${STUB_NO_RESET:-}" ] || jq --arg n "$name" --argjson r "$reset" '(.accounts[] | select(.name == $n) | .quota.unified5hReset) = $r' "$LOG_DIR/status.json" >"$LOG_DIR/status.tmp" && mv "$LOG_DIR/status.tmp" "$LOG_DIR/status.json"
[ "${STUB_CLAUDE_EXIT:-0}" = 0 ] || exit "$STUB_CLAUDE_EXIT"
EOF
cat >"$BIN/sleep" <<'EOF'
#!/usr/bin/env bash
echo "$1" >>"$LOG_DIR/sleep"
touch "$LOG_DIR/slept"
[ -z "${STUB_THROTTLE_AFTER_SLEEP:-}" ] || { jq '.accounts[].status = "throttled"' "$LOG_DIR/status.json" >"$LOG_DIR/s.tmp" && mv "$LOG_DIR/s.tmp" "$LOG_DIR/status.json"; }
echo $(( $(cat "$WARMUP_CLOCK_FILE") + $1 * 1000 )) >"$WARMUP_CLOCK_FILE"
EOF
chmod +x "$BIN/teamclaude" "$BIN/claude" "$BIN/sleep"
printf '{"proxy":{"apiKey":"k-123"}}' >"$WORK/tc.json"

acct() {
    jq -nc --arg n "$1" '{name: $n, type: "oauth", provider: "anthropic", status: "active", disabled: false, cordoned: false,
        entitlementDeniedUntil: null, quota: {unified5hReset: null, unified7d: 0.1, sessionWindowStated: true}} | '"$2"
}
set_status() {
    local list
    list=$(printf '%s\n' "$@" | jq -sc '.')
    jq -nc --argjson a "$list" '{server: {port: 3456}, warm: {enabled: false}, accounts: $a}' >"$WORK/log/status.json"
}
STATE="$WORK/state/state.json"
set_state() { mkdir -p "$WORK/state"; printf '%s' "$1" >"$STATE"; }
fresh() {
    rm -rf "$WORK/log" "$WORK/state"
    mkdir -p "$WORK/log"
    echo "$NOW" >"$WORK/log/clock"
}
run_warm() {
    status=0
    env PATH="$BIN:$PATH" LOG_DIR="$WORK/log" WARMUP_STATE_DIR="$WORK/state" WARMUP_CLOCK_FILE="$WORK/log/clock" \
        TEAMCLAUDE_CONFIG="$WORK/tc.json" WARMUP_ONCE=1 "$@" bash "$SCRIPT" >"$WORK/log/stdout" 2>"$WORK/log/stderr" || status=$?
}
calls() { [ -f "$WORK/log/claude" ] && wc -l <"$WORK/log/claude" || echo 0; }
no_call() { [ "$(calls)" = 0 ]; }
one_call() { [ "$(calls)" = 1 ]; }
st() { jq -r ".accounts[\"$1\"].$2" "$STATE"; }
st_is() { [ "$(st "$1" "$2")" = "$3" ]; }
seeded_a() { set_state '{"accounts":{"a":{"seeded":true,"lastReset":null,"warmNotBefore":null,"holdUntil":null,"lastAttemptAt":null}}}'; }

fresh; set_status "$(acct a .)"; seeded_a
run_warm
check 'warm: exit 0' [ "$status" -eq 0 ]
check 'warm: one claude call' one_call
check 'warm: args, base url and key' grep -qxF -- '-p --bare --model haiku --output-format text hi|http://127.0.0.1:3456/tc-acct/a|k-123' "$WORK/log/claude"
check 'warm: lastReset' st_is a lastReset $((NOW + 5 * HOUR))
check 'warm: holdUntil is reset minus 2 min' st_is a holdUntil $((NOW + 5 * HOUR - 120000))
check 'warm: lastAttemptAt' st_is a lastAttemptAt "$NOW"
check 'warm: seeded' st_is a seeded true

fresh; set_status "$(acct vergil@krane-solutions.com .)"; set_state '{"accounts":{"vergil@krane-solutions.com":{"seeded":true}}}'
run_warm
check 'pin: email encoded' grep -qF '/tc-acct/vergil%40krane-solutions.com|' "$WORK/log/claude"
fresh; set_status "$(acct 'a b/c' .)"; set_state '{"accounts":{"a b/c":{"seeded":true}}}'
run_warm
check 'pin: space and slash encoded' grep -qF '/tc-acct/a%20b%2Fc|' "$WORK/log/claude"
check 'pin: state keyed by raw name' st_is 'a b/c' lastAttemptAt "$NOW"

skipcase() {
    fresh; set_status "$(acct a "$1")"; seeded_a; run_warm
    check "skip list: $2" no_call
}
skipcase '.status = "error"' 'status error'
skipcase '.status = "exhausted"' 'status exhausted'
skipcase '.status = "throttled"' 'status throttled'
skipcase ".entitlementDeniedUntil = $((NOW + 60000))" 'entitlement cooldown'
skipcase '.quota.unified7d = 1' 'weekly full'
skipcase '.type = "api"' 'type api'
skipcase '.provider = "codex"' 'provider codex'
skipcase '.quota.sessionWindowStated = false' 'no session window'
fresh; set_status "$(acct a '.disabled = true')"; seeded_a; run_warm; check 'disabled is still warmed' one_call
fresh; set_status "$(acct a '.cordoned = true')"; seeded_a; run_warm; check 'cordoned is still warmed' one_call
fresh; set_status "$(acct a ".entitlementDeniedUntil = $((NOW - 60000))")"; seeded_a; run_warm; check 'expired entitlement cooldown is warmed' one_call

fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 10 * 60000))")"; seeded_a; run_warm
check 'running window more than 2 min away: no call' no_call
fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 90000))")"; seeded_a; run_warm
check 'reset 90 s away: one call' one_call
check 'reset 90 s away: slept about 100 s' grep -qxF 100 "$WORK/log/sleep"
check 'reset 90 s away: attempt after the reset' [ "$(st a lastAttemptAt)" -ge $((NOW + 100000)) ]

fresh; set_status "$(acct a .)"; set_state "$(jq -nc --argjson h $((NOW + 60000)) '{accounts: {a: {seeded: true, holdUntil: $h}}}')"; run_warm
check 'hold in the future: no call' no_call

fresh; set_status "$(acct a .)"; seeded_a; run_warm STUB_CLAUDE_EXIT=1 STUB_NO_RESET=1
check 'failed warm-up: held 5 h from the attempt' st_is a holdUntil $((NOW + 5 * HOUR))
check 'failed warm-up: error logged' grep -q 'failed (claude exit 1)' "$WORK/log/stderr"
echo $((NOW + 60000)) >"$WORK/log/clock"; rm -f "$WORK/log/claude"; run_warm STUB_CLAUDE_EXIT=1 STUB_NO_RESET=1
check 'failed warm-up: no retry one minute later' no_call

fresh; set_status "$(acct a .)"; seeded_a; run_warm STUB_NO_RESET=1
check 'no reset after warm-up: held 5 h' st_is a holdUntil $((NOW + 5 * HOUR))
check 'no reset after warm-up: lastReset unchanged' st_is a lastReset null

fresh; set_status "$(acct a .)"; seeded_a; jq '.warm.enabled = true' "$WORK/log/status.json" >"$WORK/log/s.tmp"; mv "$WORK/log/s.tmp" "$WORK/log/status.json"; run_warm
check 'warm.enabled: no call' no_call
check 'warm.enabled: error logged' grep -q 'warm.enabled' "$WORK/log/stderr"

fresh; set_status "$(acct a .)"; seeded_a; before=$(sha256sum "$STATE")
run_warm STUB_STATUS_EXIT=1
check 'status fails: no call' no_call
check 'status fails: state untouched' [ "$(sha256sum "$STATE")" = "$before" ]
run_warm STUB_STATUS_RAW='not json'
check 'status invalid: no call' no_call
check 'status invalid: state untouched' [ "$(sha256sum "$STATE")" = "$before" ]

poll_at() { echo "$1" >"$WORK/log/clock"; run_warm "${@:2}"; }
next_time() {
    jq -nr --argjson now "$(cat "$WORK/log/clock")" --slurpfile s "$WORK/log/status.json" --slurpfile st "$STATE" '
        [$s[0].accounts[].quota.unified5hReset | select(. != null) | ., . - 120000]
        + [$st[0].accounts[]? | .warmNotBefore, .holdUntil]
        | map(select(. != null and . > $now)) | min // empty'
}
advance_until() {
    local end=$1 next
    shift
    while :; do
        run_warm "$@"
        cat "$WORK/log/stderr" >>"$WORK/log/all"
        next=$(next_time)
        [ -n "$next" ] || break
        next=$((GRID0 + (next - GRID0 + 59999) / 60000 * 60000))
        [ "$next" -le "$end" ] || break
        echo "$next" >"$WORK/log/clock"
    done
    echo "$end" >"$WORK/log/clock"
}
sim_start() {
    fresh
    GRID0=$NOW
    : >"$WORK/log/all"
    set_state '{"accounts":{}}'
}
times_of() { awk -v n="$1" '$2 == n { print $1 }' "$WORK/log/times"; }
first_time_of() { times_of "$1" | head -n 1; }
within() { [ "$(( $1 - $2 ))" -ge -60000 ] && [ "$(( $1 - $2 ))" -le 70000 ]; }
placed_pending() { [ "$(st "$1" warmNotBefore)" != null ]; }
no_early() { [ ! -s "$WORK/log/early" ]; }

fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 4 * HOUR))")"; set_state '{"accounts":{}}'; run_warm
check 'adoption: no call' no_call
check 'adoption: seeded' st_is a seeded true
check 'adoption: lastReset' st_is a lastReset $((NOW + 4 * HOUR))

sim_start; set_status "$(acct a0 .)" "$(acct a1 .)" "$(acct a2 .)"
advance_until $((NOW + 6 * HOUR))
check 'seeding from scratch: a0 now' within "$(first_time_of a0)" "$NOW"
check 'seeding from scratch: a1 at 100 min' within "$(first_time_of a1)" $((NOW + 100 * 60000))
check 'seeding from scratch: a2 at 200 min' within "$(first_time_of a2)" $((NOW + 200 * 60000))
check 'seeding from scratch: no early warm-up' no_early

sim_start; set_status "$(acct a0 ".quota.unified5hReset = $((NOW + 100 * 60000))")" "$(acct a1 ".quota.unified5hReset = $((NOW + 200 * 60000))")" "$(acct a2 ".quota.unified5hReset = $((NOW + 300 * 60000))")" "$(acct n .)"
poll_at "$NOW"
check 'seeding into a gap: placed at the midpoint' st_is n warmNotBefore $((NOW + 50 * 60000))
check 'seeding into a gap: not warmed yet' no_call
poll_at $((NOW + 49 * 60000))
check 'seeding into a gap: not warmed before its time' no_call
poll_at $((NOW + 51 * 60000))
check 'seeding into a gap: warmed at its time' one_call

sim_start; set_status "$(acct a .)"; set_state "$(jq -nc --argjson w $((NOW + 30 * 60000)) '{accounts: {a: {seeded: true, warmNotBefore: $w}}}')"
poll_at $((NOW + 29 * 60000)); check 'warmNotBefore: not before its time' no_call
poll_at $((NOW + 31 * 60000)); check 'warmNotBefore: warmed after its time' one_call

sim_start; set_status "$(acct a ".quota.unified5hReset = $((NOW + 4 * HOUR))")"; set_state "$(jq -nc --argjson w $((NOW + 30 * 60000)) '{accounts: {a: {seeded: true, warmNotBefore: $w}}}')"
poll_at $((NOW + 10 * 60000))
check 'window started meanwhile: no call' no_call
check 'window started meanwhile: warmNotBefore cleared' st_is a warmNotBefore null

sim_start; set_status "$(acct a ".quota.unified5hReset = $((NOW + 60000))")" "$(acct b ".quota.unified5hReset = $((NOW + 60000))")"
set_state "$(jq -nc --argjson r $((NOW + 60000)) '{accounts: {a: {seeded: true, lastReset: $r}, b: {seeded: true, lastReset: $r}}}')"
poll_at "$NOW"
check 'chain step clump: only b warmed' one_call
check 'chain step clump: b warmed at reset + 10 s' [ "$(first_time_of b)" = $((NOW + 70000)) ]
check 'chain step clump: a delayed by 37.5 min' st_is a warmNotBefore $((NOW + 70000 + 2250000))
poll_at $((NOW + 70000 + 2250000 + 30000))
check 'chain step clump: a warmed once, at its time' [ "$(times_of a | wc -l)" = 1 ]
check 'chain step clump: a not recomputed' st_is a warmNotBefore null

fresh; set_status "$(acct a .)"; set_state '{"accounts":{"a":{"seeded":true},"gone":{"seeded":true}}}'; run_warm
check 'vanished: entry dropped' [ "$(jq -r '.accounts | has("gone")' "$STATE")" = false ]
check 'vanished: logged once, naming it' [ "$(grep -c 'gone' "$WORK/log/stderr")" = 1 ]
fresh; set_status "$(acct a .)" "$(acct gone .)"; set_state '{"accounts":{"a":{"seeded":true,"holdUntil":99999999999999}}}'; run_warm
check 'returning name: placed as new' grep -q 'placed gone' "$WORK/log/stderr"

for bad in 'not json' ''; do
    fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 4 * HOUR))")" "$(acct b .)"; mkdir -p "$WORK/state"; printf '%s' "$bad" >"$STATE"
    run_warm
    check "state file '$bad': exit 0" [ "$status" -eq 0 ]
    check "state file '$bad': future reset adopted" st_is a seeded true
    check "state file '$bad': idle account placed" placed_pending b
done
fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 4 * HOUR))")" "$(acct b .)"; run_warm
check 'state file missing: future reset adopted' st_is a seeded true
check 'state file missing: idle account placed' placed_pending b

out=$(plc 29937610 '[29937600,29938000,29938400]' '["x"]'); check 'place epoch-sized phases' placed_is x 29937650

P=18000000
final_dev_min() {
    jq -nr --argjson now "$(cat "$WORK/log/clock")" --argjson P "$P" --slurpfile s "$WORK/log/status.json" --slurpfile st "$STATE" '
        [$s[0].accounts[] | .name as $n | ($st[0].accounts[$n] // {}) as $e
            | if (.quota.unified5hReset // 0) > $now then .quota.unified5hReset
              elif $e.warmNotBefore != null then $e.warmNotBefore else $e.lastReset end]
        | map(select(. != null) | ((. % $P) + $P) % $P) | sort as $p | ($p | length) as $n
        | if $n < 2 then 0 else
            ([range(0; $n) | (if . + 1 < $n then $p[. + 1] - $p[.] else $P - ($p[$n - 1] - $p[0]) end)]
                | map(. - $P / $n | fabs) | max) / 60000 end'
}
gaps_within() { awk -v d="$(final_dev_min)" -v t="$1" 'BEGIN { exit !(d <= t) }'; }
delays_capped() {
    sed -n 's/.*(rebalance \(.*\))$/\1/p' "$WORK/log/all" | jq -s --argjson P "$P" 'all(.waitMs <= ([3600000, $P / .n / 4] | min))' | grep -qx true
}
add_account() { jq --argjson a "$(acct "$1" .)" '.accounts += [$a]' "$WORK/log/status.json" >"$WORK/log/s.tmp"; mv "$WORK/log/s.tmp" "$WORK/log/status.json"; }
remove_account() { jq --arg n "$1" '.accounts |= map(select(.name != $n))' "$WORK/log/status.json" >"$WORK/log/s.tmp"; mv "$WORK/log/s.tmp" "$WORK/log/status.json"; }
scratch_accounts() { local i list=(); for ((i = 0; i < $1; i++)); do list+=("$(acct "a$i" .)"); done; set_status "${list[@]}"; }
reset_accounts() {
    local n=$1 step=$2 i list=()
    for ((i = 0; i < n; i++)); do list+=("$(acct "a$i" ".quota.unified5hReset = $((NOW + 5 * HOUR + i * step))")"); done
    set_status "${list[@]}"
}
cycles() { echo $((GRID0 + $1 * P)); }
verdict() {
    local name=$1 tol=$2
    check "$name: gaps within $tol min of even" gaps_within "$tol"
    check "$name: no early warm-up" no_early
    check "$name: delays capped" delays_capped
}


sc_scratch3() { sim_start; scratch_accounts 3; advance_until "$(cycles 60)"; verdict 'scenario scratch 3' 20; }
sc_add() { sim_start; scratch_accounts 3; advance_until "$(cycles 12)"; add_account n; advance_until "$(cycles 60)"; verdict 'scenario add a 4th' 20; }
sc_remove() { sim_start; scratch_accounts 4; advance_until "$(cycles 12)"; remove_account a2; advance_until "$(cycles 60)"; verdict 'scenario remove one of 4' 20; }
sc_remove_add() { sim_start; scratch_accounts 4; advance_until "$(cycles 12)"; remove_account a2; advance_until "$(cycles 24)"; add_account n; advance_until "$(cycles 60)"; verdict 'scenario remove then add' 20; }
sc_clump() { sim_start; reset_accounts "$1" 50000; advance_until "$(cycles 60)"; verdict "scenario clump of $1" 20; }
sc_identical() { sim_start; reset_accounts "$1" 5000; advance_until "$(cycles 60)"; verdict "scenario identical start of $1" 20; }
sc_identical_rounded() { sim_start; reset_accounts "$1" 5000; advance_until "$(cycles 60)" STUB_ROUND=600000; verdict "scenario identical start of $1, rounded" 30; }
sc_pair() {
    local x=$1 y=$2
    sim_start
    set_status "$(acct "$x" ".quota.unified5hReset = $((NOW + 5 * HOUR))")" "$(acct "$y" ".quota.unified5hReset = $((NOW + 5 * HOUR + 600060))")" "$(acct c ".quota.unified5hReset = $((NOW + 5 * HOUR + 150 * 60000))")"
    advance_until "$(cycles 60)"; verdict "scenario pair 10.001 min apart, $x first" 20
}

scenario() {
    local id=$1
    shift
    while [ "$(jobs -rp | wc -l)" -ge 8 ]; do wait -n || true; done
    (
        WORK="$WORK/$id"
        STATE="$WORK/state/state.json"
        mkdir -p "$WORK"
        failures=0
        "$@"
        exit "$failures"
    ) >"$WORK/out.$id" 2>&1 &
    JOB_IDS+=("$id")
}
JOB_IDS=()
scenario 01 sc_scratch3
scenario 02 sc_add
scenario 03 sc_remove
scenario 04 sc_remove_add
scenario 05 sc_clump 4
scenario 06 sc_clump 6
for n in 2 3 4 5 6 7 8; do scenario "i$n" sc_identical "$n"; done
for n in 2 3 4 5 6 7; do scenario "r$n" sc_identical_rounded "$n"; done
scenario p1 sc_pair a b
scenario p2 sc_pair b a
wait
for id in "${JOB_IDS[@]}"; do
    cat "$WORK/out.$id"
    failures=$((failures + $(grep -c '^FAIL' "$WORK/out.$id" || true)))
done

fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 90000))")"; seeded_a; run_warm STUB_THROTTLE_AFTER_SLEEP=1
check 'throttled during the wait: no call' no_call

fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 90000))")" "$(acct b .)"
set_state '{"accounts":{"a":{"seeded":true},"b":{"seeded":true}}}'; run_warm STUB_STATUS_FAIL_AFTER_SLEEP=1
no_empty_rebalance() { ! grep -q '(rebalance )' "$WORK/log/stderr"; }
check 'status fails after the wait: no empty rebalance' no_empty_rebalance

fresh; set_status "$(acct a .)" "$(acct b .)"; set_state "$(jq -nc --argjson w $((NOW - 1000)) '{accounts: {a: {seeded: true, warmNotBefore: $w}, b: {seeded: true, warmNotBefore: $w}}}')"; run_warm
check 'claude does not eat the account list: both warmed' [ "$(calls)" = 2 ]

fresh; set_status "$(acct a .)"; seeded_a; run_warm STUB_CLAUDE_EXIT=1
check 'failed warm-up that opened a window: lastReset stored' st_is a lastReset $((NOW + 5 * HOUR))
check 'failed warm-up that opened a window: hold ends before the reset' st_is a holdUntil $((NOW + 5 * HOUR - 120000))

fresh; set_status "$(acct a ".quota.unified5hReset = $((NOW + 4 * HOUR))")" "$(acct b .)"; mkdir -p "$WORK/state"; printf 'not json' >"$STATE"; run_warm
check 'corrupt state: logged' grep -q 'state file' "$WORK/log/stderr"

echo
if [ "$failures" -eq 0 ]; then echo 'all passed'; else echo "$failures failed"; exit 1; fi
