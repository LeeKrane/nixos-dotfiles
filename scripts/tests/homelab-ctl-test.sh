#!/usr/bin/env bash
# Run: nix shell nixpkgs#jq --command bash scripts/tests/homelab-ctl-test.sh
set -euo pipefail

SCRIPT="$(dirname "$(readlink -f "$0")")/../homelab-ctl.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/fix" "$WORK/state"
export XDG_STATE_HOME="$WORK/state"
export LOG="$WORK/calls" FIX="$WORK/fix"
OFF="$XDG_STATE_HOME/homelab-ctl/off"

command cat >"$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [ "$2" = show ]; then
    unit="${*: -1}"
    if [ -f "$FIX/show-$unit" ]; then command cat "$FIX/show-$unit"; else
        printf 'ActiveState=inactive\nSubState=dead\nMemoryCurrent=[not set]\nActiveEnterTimestamp=@5\nInactiveExitTimestamp=\n'
    fi
    exit 0
fi
printf 'systemctl %s | off=%s\n' "$*" "$(ls "$XDG_STATE_HOME/homelab-ctl/off" 2>/dev/null | tr '\n' ,)" >>"$LOG"
[ -z "${SLOW:-}" ] || { echo "begin $*" >>"$LOG.order"; sleep 0.3; echo "end $*" >>"$LOG.order"; }
[ -z "${SC_FAIL:-}" ] || exit 1
EOF
command cat >"$WORK/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s | off=%s\n' "$*" "$(ls "$XDG_STATE_HOME/homelab-ctl/off" 2>/dev/null | tr '\n' ,)" >>"$LOG"
EOF
command cat >"$WORK/bin/ss" <<'EOF'
#!/usr/bin/env bash
command cat "$FIX/ss" 2>/dev/null || true
EOF
command cat >"$WORK/bin/journalctl" <<'EOF'
#!/usr/bin/env bash
case " $* " in
    *" --user "*) command cat "$FIX/journal-spt" 2>/dev/null || true ;;
    *) command cat "$FIX/journal-restic" 2>/dev/null || true ;;
esac
EOF
chmod +x "$WORK/bin/"*
export PATH="$WORK/bin:$PATH"

failures=0
check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}
reset() { rm -rf "$WORK/state"/* "$LOG" "$LOG.order" "${FIX:?}"/*; }
calls() { command cat "$LOG" 2>/dev/null || true; }
js() { bash "$SCRIPT" status | jq -e "$1" >/dev/null; }

declare -A UNIT=([spt]=spt-server [hl1]=spt-headless [hl2]=spt-headless-2 [mc]=minecraft-server [rust]=rust-server [ark]=ark-server)
for id in spt hl1 hl2 mc rust ark; do
    for verb in start restart stop; do
        reset
        bash "$SCRIPT" "$verb" "$id"
        check "$verb $id" [ "$(calls)" = "systemctl --user --no-block $verb ${UNIT[$id]}.service | off=" ]
    done
    reset
    bash "$SCRIPT" enable-start "$id"
    check "enable-start $id" [ "$(calls)" = "systemctl --user --no-block start ${UNIT[$id]}.service | off=" ]
    reset
    bash "$SCRIPT" stop-disable "$id"
    check "stop-disable $id" [ "$(calls)" = "systemctl --user --no-block stop ${UNIT[$id]}.service | off=$id," ]
    check "stop-disable $id marker" [ -f "$OFF/$id" ]
    bash "$SCRIPT" enable "$id"
    check "enable $id removes marker" [ ! -e "$OFF/$id" ]
    check "enable $id calls no systemctl" [ "$(calls | wc -l)" = 1 ]
done

SC=/run/current-system/sw/bin/systemctl
for verb in start restart stop; do
    reset
    bash "$SCRIPT" "$verb" wg1
    check "$verb wg1" [ "$(calls)" = "sudo -n $SC --no-block $verb wg-quick-wg1.service | off=" ]
done
reset
bash "$SCRIPT" stop-disable wg1
check 'stop-disable wg1' [ "$(calls)" = "sudo -n $SC --no-block stop wg-quick-wg1.service | off=wg1," ]
bash "$SCRIPT" enable-start wg1
check 'enable-start wg1 removes marker' [ ! -e "$OFF/wg1" ]

reset
mkdir -p "$OFF"
touch "$OFF/hl1" "$OFF/hl2" "$OFF/mc" "$OFF/rust" "$OFF/ark"
bash "$SCRIPT" autostart
check 'autostart starts only what is not marked off' [ "$(calls | sed 's/ | off=.*//' | tr '\n' ';')" = "systemctl --user --no-block start spt-server.service;sudo -n $SC --no-block start wg-quick-wg1.service;" ]
reset
rc=0
SC_FAIL=1 bash "$SCRIPT" autostart || rc=$?
check 'autostart survives failing starts' [ "$rc" = 0 ]

reset
mkdir -p "$OFF"
touch "$OFF/mc"
bash "$SCRIPT" enable-start mc
check 'enable-start removes marker before start' [ "$(calls)" = "systemctl --user --no-block start minecraft-server.service | off=" ]

for bad in "foo spt" "start x" "start spt;rm" "start" "status spt" ""; do
    reset
    rc=0
    # shellcheck disable=SC2086
    bash "$SCRIPT" $bad 2>/dev/null || rc=$?
    check "exit 2 for '$bad'" [ "$rc" = 2 ]
    check "no calls for '$bad'" [ -z "$(calls)" ]
done
reset
rc=0
bash "$SCRIPT" start 'spt;rm' 2>/dev/null || rc=$?
check 'metachar id rejected' [ "$rc" = 2 ]
check 'metachar id runs nothing' [ -z "$(calls)" ]

reset
rc=0
SC_FAIL=1 bash "$SCRIPT" enable-start spt || rc=$?
check 'failed start exits non-zero' [ "$rc" != 0 ]
check 'failed start leaves marker removed' [ ! -e "$OFF/spt" ]
reset
rc=0
SC_FAIL=1 bash "$SCRIPT" stop-disable spt || rc=$?
check 'failed stop leaves marker written' [ -f "$OFF/spt" ]

reset
SLOW=1 bash "$SCRIPT" start spt &
SLOW=1 bash "$SCRIPT" restart hl1 &
wait
check 'simultaneous calls do not interleave' [ "$(awk '{print $1}' "$LOG.order" | tr '\n' ' ')" = "begin end begin end " ]

reset
printf 'ActiveState=active\nSubState=running\nMemoryCurrent=123456\nActiveEnterTimestamp=@5\nInactiveExitTimestamp=@1700000000\n' >"$FIX/show-spt-server.service"
check 'status keys' js '(keys|sort) == ["ark","backups","hl1","hl2","mc","rust","spt","wg1"] and (.spt|keys|sort) == ["active","autostart","memory","players","since","sub","unit"]'
check 'status unit/active/sub' js '.spt.unit == "spt-server" and .spt.active == "active" and .spt.sub == "running"'
check 'status since number' js '.spt.since == 1700000000'
check 'status memory number' js '.spt.memory == 123456'
check 'status memory null' js '.hl1.memory == null'
check 'since follows InactiveExitTimestamp, not ActiveEnterTimestamp' js '.spt.since == 1700000000 and .hl1.since == null'
check 'status since null when never started' js '.hl1.since == null'
check 'status autostart true' js '.spt.autostart == true'
mkdir -p "$OFF"
touch "$OFF/spt"
check 'status autostart false with marker' js '.spt.autostart == false'
rm "$OFF/spt"

printf '0 0 10.0.0.1:6969 203.0.113.5:40001\n0 0 10.0.0.1:7828 203.0.113.5:40002\n0 0 10.0.0.1:6969 203.0.113.5:40003\n' >"$FIX/ss"
check 'one remote ip with three connections counts 1' js '.spt.players == 1'
printf '0 0 127.0.0.1:6969 127.0.0.1:40001\n0 0 [::1]:6969 [::1]:40002\n0 0 [::ffff:127.0.0.1]:6969 [::ffff:127.0.0.1]:40003\n0 0 127.0.0.1:6969 127.0.0.1:40004\n' >"$FIX/ss"
check 'loopback v4 and v6 count 0' js '.spt.players == 0'
printf '0 0 10.0.0.1:6969 203.0.113.5:1\n0 0 10.0.0.1:6969 203.0.113.6:2\n0 0 [fd00::1]:25565 [fd00::9]:3\n0 0 10.0.0.1:9999 203.0.113.7:4\n' >"$FIX/ss"
check 'two remote ips count 2' js '.spt.players == 2'
check 'mc counts its port' js '.mc.players == 1'
check 'headless has no players' js '.hl1.players == null and .hl2.players == null'
check 'rust has no players' js '.rust.players == null'
check 'ark has no players' js '.ark.players == null'
printf 'ActiveState=active\nSubState=exited\nMemoryCurrent=[not set]\nInactiveExitTimestamp=@1700000000\n' >"$FIX/show-wg-quick-wg1.service"
check 'wg1 status from its unit' js '.wg1.unit == "wg-quick-wg1" and .wg1.active == "active" and .wg1.players == null and .wg1.memory == null'

printf '1700000100.1 h systemd[1]: Finished restic.\n1700000200.2 h systemd[1]: restic.service: Failed with result.\n' >"$FIX/journal-restic"
printf '1700000300.5 h systemd[1]: Finished SPT backup.\n' >"$FIX/journal-spt"
check 'failed after finished is ok false' js '.backups.restic.finished == 1700000100 and .backups.restic.ok == false'
check 'finished only is ok true' js '.backups.spt.finished == 1700000300 and .backups.spt.ok == true'
: >"$FIX/journal-restic"
rm "$FIX/journal-spt"
check 'empty journal is null' js '.backups.restic.finished == null and .backups.restic.ok == null and .backups.spt.finished == null'

reset
mkdir -p "$WORK/run"
export XDG_RUNTIME_DIR="$WORK/run"
rc=0
bash "$SCRIPT" console mc </dev/null 2>/dev/null || rc=$?
check 'console without a running server exits 1' [ "$rc" = 1 ]
rc=0
bash "$SCRIPT" console spt </dev/null 2>/dev/null || rc=$?
check 'console only for mc' [ "$rc" = 2 ]
mkfifo "$XDG_RUNTIME_DIR/minecraft-server.stdin"
exec 7<>"$XDG_RUNTIME_DIR/minecraft-server.stdin"
printf 'list\nsay hi\n' | bash "$SCRIPT" console mc >/dev/null
timeout 5 head -n 2 <&7 >"$WORK/console-out"
exec 7<&-
check 'console forwards typed lines to the fifo' [ "$(tr '\n' ,<"$WORK/console-out")" = "list,say hi," ]

rc=0
exec 7<>"$XDG_RUNTIME_DIR/minecraft-server.stdin"
{ echo list; sleep 0.3; } | bash "$SCRIPT" console mc >/dev/null 2>&1 || rc=$?
check 'console exits 0 on end of input even if the log follower is gone' [ "$rc" = 0 ]
{ echo list; sleep 0.6; echo say; } | bash "$SCRIPT" console mc >/dev/null 2>&1 &
pid=$!
sleep 0.3
rm -f "$XDG_RUNTIME_DIR/minecraft-server.stdin"
wait "$pid" || true
exec 7<&-
check 'console never recreates a removed fifo' [ ! -e "$XDG_RUNTIME_DIR/minecraft-server.stdin" ]

[ "$failures" = 0 ] || { echo "$failures failed"; exit 1; }
