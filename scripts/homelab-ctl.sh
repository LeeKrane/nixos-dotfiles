#!/usr/bin/env bash
set -euo pipefail

state="${XDG_STATE_HOME:-$HOME/.local/state}/homelab-ctl"
ids="spt hl1 hl2 mc rust ark wg1"

usage() { echo "usage: homelab-ctl status | autostart | start|enable|enable-start|restart|stop|stop-disable <spt|hl1|hl2|mc|rust|ark|wg1> | console mc" >&2; exit 2; }

unit_of() {
    case "$1" in
        spt) echo spt-server ;;
        hl1) echo spt-headless ;;
        hl2) echo spt-headless-2 ;;
        mc) echo minecraft-server ;;
        rust) echo rust-server ;;
        ark) echo ark-server ;;
        wg1) echo wg-quick-wg1 ;;
    esac
}

ports_of() {
    case "$1" in
        spt) echo 6969 7828 7829 38473 ;;
        mc) echo 25565 ;;
    esac
}

players() {
    ss -tnH state established | awk -v ports="$*" '
        BEGIN { n = split(ports, p, " "); for (i = 1; i <= n; i++) want[p[i]] = 1 }
        {
            l = $3; sub(/.*:/, "", l)
            if (!(l in want)) next
            a = $4; sub(/:[0-9]+$/, "", a); gsub(/[][]/, "", a)
            if (a == "::1" || a ~ /^127\./ || a ~ /^::ffff:127\./) next
            seen[a] = 1
        }
        END { c = 0; for (k in seen) c++; print c }'
}

backup() {
    "$@" -g 'Finished|Failed' -o short-unix --no-pager 2>/dev/null | awk '
        /Finished/ { t = $1; sub(/\..*/, "", t); fin = t; ok = "true"; next }
        /Failed/ { ok = "false" }
        END { printf "{\"finished\": %s, \"ok\": %s}", (fin == "" ? "null" : fin), (ok == "" ? "null" : ok) }' || true
}

server_json() {
    local id=$1 unit active="" sub="" mem="" since="" auto=true pl=null k v scope=--user
    unit=$(unit_of "$id")
    [ "$id" = wg1 ] && scope=--system
    while IFS='=' read -r k v; do
        case "$k" in
            ActiveState) active=$v ;;
            SubState) sub=$v ;;
            MemoryCurrent) mem=$v ;;
            InactiveExitTimestamp) since=${v#@} ;;
        esac
    done < <(systemctl "$scope" show --timestamp=unix -p ActiveState -p SubState -p MemoryCurrent -p InactiveExitTimestamp "$unit.service")
    [ -e "$state/off/$id" ] && auto=false
    [ -n "$(ports_of "$id")" ] && pl=$(players "$(ports_of "$id")")
    jq -nc --arg unit "$unit" --arg active "$active" --arg sub "$sub" --arg mem "$mem" --arg since "$since" \
        --argjson auto "$auto" --argjson pl "$pl" \
        '{unit: $unit, active: $active, sub: $sub,
          since: (try ($since | tonumber) catch null),
          memory: (try ($mem | tonumber) catch null),
          autostart: $auto, players: $pl}'
}

status() {
    local id out='{}' j
    for id in $ids; do
        j=$(server_json "$id")
        out=$(jq -c --arg id "$id" --argjson j "$j" '.[$id] = $j' <<<"$out")
    done
    jq -c --argjson r "$(backup journalctl -u restic-backups-default)" \
        --argjson s "$(backup journalctl --user -u spt-backup)" \
        '.backups = {restic: $r, spt: $s}' <<<"$out"
}

verb=${1:-}
id=${2:-}

if [ "$verb" = status ]; then
    [ "$#" -eq 1 ] || usage
    status
    exit 0
fi

if [ "$verb" = autostart ]; then
    [ "$#" -eq 1 ] || usage
    for id in $ids; do
        [ -e "$state/off/$id" ] || bash "$0" start "$id" || true
    done
    exit 0
fi

[ "$#" -eq 2 ] || usage
case "$id" in spt | hl1 | hl2 | mc | rust | ark | wg1) ;; *) usage ;; esac
case "$verb" in start | enable | enable-start | restart | stop | stop-disable | console) ;; *) usage ;; esac

if [ "$verb" = console ]; then
    [ "$id" = mc ] || usage
    fifo="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/minecraft-server.stdin"
    [ -p "$fifo" ] || { echo "minecraft-server is not running" >&2; exit 1; }
    journalctl --user -u minecraft-server.service -n 50 -f -o cat &
    trap 'kill $! 2>/dev/null || true' EXIT
    exec 3>"$fifo"
    while IFS= read -r line; do printf '%s\n' "$line" >&3; done
    exit 0
fi

unit=$(unit_of "$id")
mkdir -p "$state/off"
exec 9<"$state"
flock 9

ctl() {
    if [ "$id" = wg1 ]; then
        sudo -n /run/current-system/sw/bin/systemctl --no-block "$1" "$unit.service"
    else
        systemctl --user --no-block "$1" "$unit.service"
    fi
}

case "$verb" in
    start | restart | stop) ctl "$verb" ;;
    enable) rm -f "$state/off/$id" ;;
    enable-start)
        rm -f "$state/off/$id"
        ctl start
        ;;
    stop-disable)
        touch "$state/off/$id"
        ctl stop
        ;;
esac
