#!/usr/bin/env bash
# Env (tests): WARMUP_ONCE, WARMUP_CLOCK_FILE, WARMUP_STATE_DIR, TEAMCLAUDE_CONFIG, WARMUP_POLL_SECONDS. Subcommands: rebalance, place.
# shellcheck disable=SC2016 # jq programs hold $variables
set -euo pipefail

PERIOD=18000000
TOLERANCE=1200000
CLUSTER_WIDTH=600000
STEP_CAP=3600000
WAIT_WINDOW=120000
BUFFER=10000
POLL_SECONDS="${WARMUP_POLL_SECONDS:-60}"
STATE_DIR="${WARMUP_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/teamclaude-warmup}"
STATE_FILE="$STATE_DIR/state.json"
CONFIG="${TEAMCLAUDE_CONFIG:-$HOME/.config/teamclaude.json}"

JQ_LIB='def ms: if type == "string" then (sub("\\.[0-9]+"; "") | fromdate * 1000) else . end;
    def eligible: .type == "oauth" and .provider == "anthropic" and .quota.sessionWindowStated != false;
    def reason($now):
        if .status == "error" or .status == "exhausted" or .status == "throttled" then "status " + .status
        elif ((try (.entitlementDeniedUntil | ms) catch 0) // 0) > $now then "entitlement cooldown"
        elif (.quota.unified7d // 0) >= 1 then "weekly quota full"
        else null end;
    def st($n): ($st.accounts[$n] // {});
    def phase($now):
        if (.quota.unified5hReset // 0) > $now then .quota.unified5hReset
        elif st(.name).warmNotBefore != null then st(.name).warmNotBefore
        elif st(.name).seeded == true and st(.name).lastReset != null then st(.name).lastReset
        else null end;
    def phased($now; $skip): [.accounts[] | select(eligible and reason($now) == null and .name != $skip)
        | {name, ts: phase($now)} | select(.ts != null)];'

declare -A SKIPPED=()
STATUS=
STATE_JSON=
STATUS_DOWN=
WARM_ENABLED_LOGGED=

log() { echo "teamclaude-warmup: $*" >&2; }

now_ms() {
    if [ -n "${WARMUP_CLOCK_FILE:-}" ]; then cat "$WARMUP_CLOCK_FILE"; else date +%s%3N; fi
}

read_status() {
    local s
    s=$(teamclaude status --json) || return 1
    jq -e 'type == "object"' >/dev/null <<<"$s" || return 1
    printf '%s' "$s"
}

pin_for() { jq -rn --arg n "$1" '$n | @uri'; }

load_state() {
    if [ -f "$STATE_FILE" ] && jq -e '.accounts | type == "object"' "$STATE_FILE" >/dev/null 2>&1; then
        jq -c . "$STATE_FILE"
    else
        [ ! -e "$STATE_FILE" ] || log "state file unreadable, starting from empty state"
        echo '{"accounts":{}}'
    fi
}

state_update() {
    local next
    next=$(jq -c "$@" <<<"$STATE_JSON") || { log "error: state update failed"; return 1; }
    STATE_JSON=$next
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$STATE_JSON" >"$STATE_FILE.tmp"
    mv "$STATE_FILE.tmp" "$STATE_FILE"
}

state_row() {
    jq -r --arg n "$1" '.accounts[$n] // {} | [(.seeded // false), (.holdUntil // 0), (.warmNotBefore // 0), (.lastReset // 0)] | @tsv' <<<"$STATE_JSON"
}

account_row() {
    jq -r --arg n "$1" --argjson now "$2" --argjson st "$STATE_JSON" "$JQ_LIB"'
        .accounts[] | select(.name == $n) | [(.quota.unified5hReset // 0), (reason($now) // "")] | @tsv' <<<"$STATUS"
}

others_json() {
    jq -c --arg n "$1" --argjson now "$2" --argjson st "$STATE_JSON" "$JQ_LIB"'phased($now; $n)' <<<"$STATUS"
}

SET_ENTRY='.accounts[$n] = ({seeded: false, lastReset: null, warmNotBefore: null, holdUntil: null, lastAttemptAt: null} + (.accounts[$n] // {}))'

warm() {
    local name=$1 port key attempt out rc=0 reset hold fresh last=null
    port=$(jq -r '.server.port' <<<"$STATUS")
    key=$(jq -r '.proxy.apiKey // ""' "$CONFIG")
    attempt=$(now_ms)
    out=$(ANTHROPIC_BASE_URL="http://127.0.0.1:$port/tc-acct/$(pin_for "$name")" ANTHROPIC_API_KEY="$key" \
        timeout -k 10 120 claude -p --bare --model haiku --output-format text hi </dev/null 2>&1) || rc=$?
    [ "$rc" -eq 0 ] || log "warm-up of $name failed (claude exit $rc): $(head -n 1 <<<"$out")"
    hold=$((attempt + PERIOD))
    if fresh=$(read_status); then STATUS=$fresh; fi
    reset=$(jq -r --arg n "$name" '[.accounts[] | select(.name == $n) | .quota.unified5hReset // 0] | first // 0' <<<"$STATUS")
    if [ "$reset" -gt "$attempt" ]; then
        last=$reset
        hold=$((reset - WAIT_WINDOW))
        log "$name has a window until $reset"
    else
        log "$name has no window after the warm-up, holding 5 h"
    fi
    state_update --arg n "$name" --argjson at "$attempt" --argjson lr "$last" --argjson hu "$hold" "$SET_ENTRY"'
        | .accounts[$n] += {seeded: true, warmNotBefore: null, lastAttemptAt: $at, holdUntil: $hu}
        | if $lr != null then .accounts[$n].lastReset = $lr else . end'
}

window_running() {
    local name=$1 reset=$2 seeded=$3 wnb=$4 last=$5
    [ "$seeded" = true ] && [ "$wnb" -eq 0 ] && [ "$last" -eq "$reset" ] && return 0
    [ "$seeded" = true ] || log "adopted $name, window resets at $reset"
    state_update --arg n "$name" --argjson r "$reset" "$SET_ENTRY"' | .accounts[$n] += {seeded: true, lastReset: $r, warmNotBefore: null}'
}

seed_all() {
    local now=$1 phases unseeded placed name at
    phases=$(others_json "" "$now" | jq -c 'map(.ts)')
    unseeded=$(jq -c --argjson now "$now" --argjson st "$STATE_JSON" "$JQ_LIB"'
        [.accounts[] | select(eligible and reason($now) == null and (.quota.unified5hReset // 0) <= $now
            and (st(.name).seeded != true) and st(.name).warmNotBefore == null) | .name]' <<<"$STATUS")
    placed=$(jq -nc --argjson now "$now" --argjson ph "$phases" --argjson u "$unseeded" '{nowMs: $now, phases: $ph, unseeded: $u}' | place)
    while IFS=$'\t' read -r name at; do
        state_update --arg n "$name" --argjson w "$at" "$SET_ENTRY"' | .accounts[$n].warmNotBefore = $w'
        log "placed $name, first warm-up in $(((at - now) / 60000)) min"
    done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' <<<"$placed")
}

chain_step() {
    local name=$1 now=$2 result wait
    result=$(jq -nc --argjson o "$(others_json "$name" "$now")" --arg n "$name" --argjson t "$now" '{others: $o, me: {name: $n, ts: $t}}' | rebalance)
    wait=$(jq -r '.waitMs' <<<"$result")
    if [ "$wait" -eq 0 ]; then
        warm "$name"
    else
        state_update --arg n "$name" --argjson w $((now + wait)) "$SET_ENTRY"' | .accounts[$n].warmNotBefore = $w'
        log "delaying $name by $((wait / 60000)) min, spacing correction (rebalance $(jq -c . <<<"$result"))"
    fi
}

process_account() {
    local name=$1 now reset reason seeded hold wnb last fresh
    now=$(now_ms)
    IFS=$'\t' read -r reset reason <<<"$(account_row "$name" "$now")"
    if [ "$reason" != "${SKIPPED[$name]:-}" ]; then
        SKIPPED[$name]=$reason
        log "$name skip list: ${reason:-cleared}"
    fi
    [ -z "$reason" ] || return 0
    IFS=$'\t' read -r seeded hold wnb last <<<"$(state_row "$name")"
    if [ "$reset" -gt "$now" ]; then
        if [ $((reset - now)) -gt "$WAIT_WINDOW" ] || [ "$seeded" != true ]; then
            window_running "$name" "$reset" "$seeded" "$wnb" "$last"
            return 0
        fi
        log "$name resets in $(((reset - now) / 1000)) s, waiting"
        sleep $(((reset - now + BUFFER + 999) / 1000))
        fresh=$(read_status) || return 0
        STATUS=$fresh
        now=$(now_ms)
        IFS=$'\t' read -r reset reason <<<"$(account_row "$name" "$now")"
        [ -z "$reason" ] || return 0
        if [ "$reset" -gt "$now" ]; then
            window_running "$name" "$reset" "$seeded" "$wnb" "$last"
            return 0
        fi
    fi
    [ "$hold" -le "$now" ] || return 0
    if [ "$wnb" -ne 0 ]; then
        [ "$now" -ge "$wnb" ] || return 0
        fresh=$(read_status) || return 0
        STATUS=$fresh
        IFS=$'\t' read -r reset reason <<<"$(account_row "$name" "$now")"
        [ -z "$reason" ] || return 0
        if [ "$reset" -gt "$now" ]; then
            window_running "$name" "$reset" "$seeded" "$wnb" "$last"
            return 0
        fi
        warm "$name"
        return 0
    fi
    if [ "$seeded" != true ]; then
        seed_all "$now"
        IFS=$'\t' read -r seeded hold wnb last <<<"$(state_row "$name")"
        [ "$wnb" -ne 0 ] && [ "$now" -ge "$wnb" ] && warm "$name"
        return 0
    fi
    chain_step "$name" "$now"
}

drop_vanished() {
    local gone
    while IFS= read -r gone; do
        [ -n "$gone" ] || continue
        log "account $gone vanished from status, state dropped"
        unset "SKIPPED[$gone]"
        state_update --arg n "$gone" 'del(.accounts[$n])'
    done < <(jq -r --argjson names "$(jq -c '[.accounts[].name]' <<<"$STATUS")" '.accounts | keys[] | select(. as $k | $names | index($k) | not)' <<<"$STATE_JSON")
}

poll() {
    if ! STATUS=$(read_status); then
        [ -n "$STATUS_DOWN" ] || log "teamclaude status unavailable, skipping polls"
        STATUS_DOWN=1
        return 0
    fi
    STATUS_DOWN=
    if jq -e '.warm.enabled == true' >/dev/null <<<"$STATUS"; then
        [ -n "$WARM_ENABLED_LOGGED" ] || log "error: .warm.enabled is true, TeamClaude's own warmup is on; warming nothing"
        WARM_ENABLED_LOGGED=1
        return 0
    fi
    WARM_ENABLED_LOGGED=
    STATE_JSON=$(load_state)
    drop_vanished
    local name
    while IFS= read -r name; do
        process_account "$name"
    done < <(jq -r --argjson now "$(now_ms)" --argjson st "$STATE_JSON" "$JQ_LIB"'[.accounts[] | select(eligible) | .name] | .[]' <<<"$STATUS" | LC_ALL=C sort)
}

main() {
    while true; do
        poll || log "poll failed"
        [ -z "${WARMUP_ONCE:-}" ] || break
        sleep "$POLL_SECONDS"
    done
}

rebalance() {
    jq -c --argjson P "$PERIOD" --argjson tol "$TOLERANCE" --argjson cw "$CLUSTER_WIDTH" --argjson cap "$STEP_CAP" '
        .me.name as $me
        | ((.others + [.me]) | map({name, p: (((.ts % $P) + $P) % $P)}) | sort_by([.p, .name])) as $s
        | ($s | length) as $n
        | if $n == 1 then {n: 1, delayMs: 0, waitMs: 0} else
            (reduce $s[] as $a ([];
                if length > 0 and ($a.p - (last | last).p) <= $cw then .[-1] += [$a] else . + [[$a]] end)
                | map(sort_by(.name)) | flatten(1)) as $all
            | ($P * $n) as $span
            | ([range(0; $n) as $i
                | ($all[$i].p * $n) as $base
                | reduce range(0; $n) as $k ({t: 0, m: 0, d: 0, anchor: $all[$i].name};
                    $all[($i + $k) % $n] as $a
                    | (((($base + $k * $P - $a.p * $n) % $span) + $span) % $span) as $d
                    | .t += $d | .m = ([.m, $d] | max) | if $a.name == $me then .d = $d else . end)]
                | sort_by([.t, .m, .anchor]) | .[0].d / $n) as $d
            | {n: $n, delayMs: ($d | round),
               waitMs: (if $d <= $tol or $d >= $P - $tol then 0 else ([$d, $cap, $P / $n / 4] | min | floor) end)}
        end'
}

place() {
    jq -c --argjson P "$PERIOD" '
        def md($x): (($x % $P) + $P) % $P;
        def gapmid($ps):
            ($ps | sort) as $s
            | ($s | length) as $n
            | [range(0; $n) | {i: ., g: (if . + 1 < $n then $s[. + 1] - $s[.] else $P - ($s[$n - 1] - $s[0]) end)}]
            | reduce .[] as $e ({g: -1, i: 0}; if $e.g > .g then $e else . end)
            | md($s[.i] + .g / 2);
        .nowMs as $now
        | (.unseeded | sort) as $u
        | if (.phases | length) == 0 then
            [$u | to_entries[] | {key: .value, value: ($now + .key * $P / ($u | length) | floor)}] | from_entries
          else
            reduce $u[] as $name ({ps: (.phases | map(md(.))), out: {}};
                gapmid(.ps) as $tp
                | .ps += [$tp] | .out[$name] = ($now + md($tp - $now) | floor)) | .out
          end'
}

case "${1:-}" in
    "") main ;;
    rebalance) rebalance ;;
    place) place ;;
    *)
        echo "usage: teamclaude-warmup [rebalance|place]" >&2
        exit 2
        ;;
esac
