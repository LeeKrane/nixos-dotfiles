# Homelab bar pill and sidebar tab Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Control and monitor the four homelab game servers (SPT, two headless, Minecraft-Horror) from an ii bar pill and left-sidebar tab, with independent manual units and persistent autostart state.

**Architecture:** A helper script `homelab-ctl` on taragarmr wraps fixed `systemctl --user` verbs and prints status JSON; all four servers become independent home-manager user units with marker-file autostart; the desktops call the helper over a dedicated ssh alias; ii gets a polling singleton, a pure-logic module, a tab and a pill in patch series `13-homelab`.

**Tech Stack:** bash + jq, Nix (NixOS + home-manager), plain JS, QML (Quickshell), node:test.

**Spec:** `docs/superpowers/specs/2026-12-02-homelab-panel-design.md`

**Order:** run after the agents-panel plan and the update-badge plan; `13-homelab` commits on the clone's `krane` tip (`krane/12-update-badge`).

## Global Constraints

- Clone `~/src/dots-hyprland`, ii root `~/src/dots-hyprland/dots/.config/quickshell/ii` (`<ii>`). Dotfiles repo `~/.dotfiles` on `main`; commit subjects lowercase verb, no body, no Claude attribution. No code comments beyond one-line directives; nix header comments that already exist are updated, not removed.
- Ids and units: `spt` = `spt-server`, `hl1` = `spt-headless`, `hl2` = `spt-headless-2`, `mc` = `minecraft-server` (all `systemctl --user`).
- Verbs: `status`, `start`, `enable`, `enable-start`, `restart`, `stop`, `stop-disable`. Unknown verb or id exits 2 and runs nothing. Actions use `systemctl --user --no-block` under `flock` on the state directory. `enable-start`: remove marker, then start. `stop-disable`: write marker, then stop. `enable`: remove marker only.
- Marker `~/.local/state/homelab-ctl/off/<id>`; no marker = autostart.
- `status` JSON: per id `{unit, active, sub, since (epoch, `--timestamp=unix`), memory (bytes, null for `[not set]`), autostart, players}`; `backups: {restic: {finished, ok}, spt: {finished, ok}}`. `players` = distinct non-loopback peer IPs (`::1` and `::ffff:127.0.0.1` count as loopback) with an established TCP connection to: `spt` 6969 7828 7829 38473, `mc` 25565; headless ids have none.
- Headless units: no `Requires=`, `StartLimitIntervalSec=30min`, `StartLimitBurst=5`, no `WantedBy`. All four units have no `WantedBy`; `homelab-autostart.service` (`RemainAfterExit=yes`) starts the ones without a marker with `--no-block`.
- ssh alias `Host homelab-panel`: `HostName` = `wg0.hub.ip`, `BatchMode yes`, `ConnectTimeout 3`, `ServerAliveInterval 5`, `ServerAliveCountMax 2`, `ControlMaster auto`, `ControlPersist 5m`, `ControlPath` under `%t`; desktop-only module, the existing `Host taragarmr` in `modules/home/common/cli.nix` is untouched. QML kills an ssh Process after 15 s.
- Polling: 60 s for the pill, 10 s with the tab visible, 3 s for 5 minutes after an action. Buttons stay disabled until a poll started after the action completes.
- Pill: unknown (no data or hub unreachable), bad (failed unit, or a non-hub host unreachable while the hub answers), warn (activating/auto-restart over 5 minutes, stopped with autostart on, backup older than 26 h or unknown or `ok == false`), else ok.
- Confirm "N players connected, continue?" before stop, restart and stop-disable when `players > 0`, and for a headless id when `spt` has players.

## Review Focus

- Three loopback connections from one IP and IPv6 loopback must not count as players; one remote IP with three connections counts 1.
- A backup journal with a `Failed` line after `Finished` reports `ok:false`.
- `stop-disable` where the stop fails still leaves the marker; `enable-start` where the start fails still removes it.
- Two simultaneous helper calls do not interleave (flock).
- Minecraft world is quiesced during the restic backup and `save-on` is sent even when the backup fails.
- SSH timeout or hub outage: pill unknown, buttons disabled, no per-host bad.

## File Structure

- Create `~/.dotfiles/scripts/homelab-ctl.sh`, `~/.dotfiles/scripts/tests/homelab-ctl-test.sh`, `~/.dotfiles/scripts/ii-agents/test-homelab.mjs`.
- Package the helper the way `pkgs.flake-update-notify` is defined (find with `rg -n flake-update-notify ~/.dotfiles -g '*.nix'`); install it for krane on taragarmr only.
- Modify `~/.dotfiles/hosts/taragarmr/spt.nix`, `mc-horror.nix`, `backup.nix`, `default.nix` (imports if a new module is added).
- Create a desktop-only module `~/.dotfiles/modules/home/desktop/homelab-ssh.nix`, imported in `modules/home/desktop/default.nix`.
- Create in `<ii>`: `services/Homelab.qml`, `services/homelab.js`, `modules/ii/sidebarLeft/Homelab.qml`, `modules/ii/sidebarLeft/homelab/ServerRow.qml`, a pill component under `modules/ii/bar/`.
- Modify in `<ii>`: `SidebarLeftContent.qml`, `modules/common/Config.qml`, `GlobalStates.qml`, `modules/ii/bar/BarContent.qml`, and the `10-icon-picker` left-button rule.
- Modify `~/.dotfiles/docs/II-INTEGRATION.md`.

---

### Task 1: Helper script `homelab-ctl.sh`

**Files:**
- Create: `scripts/homelab-ctl.sh`; Test: `scripts/tests/homelab-ctl-test.sh` (style of `server-upgrade-report-test.sh`: stubs for `systemctl`, `ss`, `journalctl`, `flock` real, temp `XDG_STATE_HOME`)

**Interfaces:**
- Produces: CLI `homelab-ctl <verb> [id]` per Global Constraints; `status` prints the JSON object.

- [ ] **Step 1: Write the failing test** with a stub-call log. Assertions: each verb for each id logs exactly the expected `systemctl --user --no-block <verb> <unit>.service` call; `enable-start` logs marker removal before the start call and `stop-disable` writes the marker before the stop call (use a stub that records `ls` of the marker dir at call time); `enable` logs no systemctl call; verb `foo`, id `x`, and id `spt;rm` exit 2 with an empty call log; `status` JSON: `players` is 1 for three connections from one remote IP, 0 for `127.0.0.1`, `::1`, `::ffff:127.0.0.1`; `autostart` false when the marker exists; `memory` null for `[not set]`; `since` a number; backups `ok:false` when a Failed line follows Finished, `finished:null` for an empty journal; a start that exits non-zero still leaves the marker removed, a stop failure leaves the marker written.
- [ ] **Step 2: Run** `bash scripts/tests/homelab-ctl-test.sh`. Expected: FAIL, script missing.
- [ ] **Step 3: Implement** `homelab-ctl.sh` (`set -euo pipefail`, fixed id-to-unit table, `flock` on the state directory for actions, `jq` for the JSON).
- [ ] **Step 4: Run** the test. Expected: all `ok`.
- [ ] **Step 5: Lint** `bash scripts/lint.sh` (the shellcheck glob covers both files). Expected: exit 0.
- [ ] **Step 6: Commit** `git add scripts/homelab-ctl.sh scripts/tests/homelab-ctl-test.sh && git commit -m "add homelab control helper"`.

### Task 2: Pure logic `homelab.js`

**Files:**
- Create: `<ii>/services/homelab.js`; Test: `scripts/ii-agents/test-homelab.mjs` (loader header as `test-logic.mjs`)

**Interfaces:**
- Produces (plain script, no imports; `server` = a `status` per-id entry plus `id`):
  - `buttons(server): string[]` of verbs, in order: inactive/failed -> `["start"]` plus `"enable-start"` when `!autostart`; active/activating -> `["restart","stop"]` plus `"stop-disable"` when `autostart` or `"enable"` when not.
  - `needsConfirm(verb: string, server: object, status: object): boolean`: only for `stop`, `restart`, `stop-disable`; true when `server.players > 0`, or for ids `hl1`/`hl2` when `status.spt.players > 0`.
  - `pillState(status: object|null, pings: {[host]: boolean}, now: number): "ok"|"warn"|"bad"|"unknown"` per Global Constraints (hub is `taragarmr`, `now` in epoch seconds).

- [ ] **Step 1: Write failing tests**: `buttons` for all state x autostart combinations (inactive, failed, active, activating, with and without autostart); `needsConfirm` for each verb, players 0/2, and the headless-with-SPT-players case; `pillState`: null status gives unknown; hub ping false gives unknown even when another host is down; non-hub host down gives bad; failed unit gives bad; activating for 301 s gives warn and 299 s gives ok; stopped with autostart on gives warn; backup 26 h + 1 s old gives warn and 26 h - 1 s gives ok; `ok:false` gives warn; `finished:null` gives warn; all healthy gives ok.
- [ ] **Step 2: Run** `node scripts/ii-agents/test-homelab.mjs`. Expected: FAIL.
- [ ] **Step 3: Implement** the three functions in `homelab.js`.
- [ ] **Step 4: Run** the test. Expected: pass.
- [ ] **Step 5: Commit** the test: `git add scripts/ii-agents/test-homelab.mjs && git commit -m "add homelab logic tests"`.

### Task 3: Server units, autostart, helper install, backup

**Files:**
- Modify: `hosts/taragarmr/spt.nix`, `hosts/taragarmr/mc-horror.nix`, `hosts/taragarmr/backup.nix`; package and install the helper (see File Structure).

**Interfaces:**
- Consumes: Task 1 script. Produces: user units `spt-server`, `spt-headless`, `spt-headless-2`, `minecraft-server` (+ `minecraft-server.socket`) and `homelab-autostart`; `homelab-ctl` on krane's PATH on taragarmr.

- [ ] **Step 1: spt.nix.** In the `headless` helper drop `Requires`, add the start limits, drop `Install`; drop `Install.WantedBy` from `spt-server`; update the header comment (independent, manual, autostart by marker).
- [ ] **Step 2: mc-horror.nix.** Set `services.minecraft-server.enable = false` and keep the firewall block; add the home-manager user `minecraft-server` service and `minecraft-server.socket` exactly as in the spec ("Server: units": `ListenFIFO=%t/minecraft-server.stdin`, `Requires`/`After`/`BindsTo`, `StandardInput=socket`, `Restart=always`, ExecStop writing `stop` and waiting for the main PID, `TimeoutStopSec=120`, real `eula.txt` in `ExecStartPre`, mrpack install step, `MemoryMax=8G`, `TimeoutStartSec=600`, hardening options); a tmpfiles `Z` rule chowning `/var/lib/mc-horror` to krane. Update the header comment with the new console path.
- [ ] **Step 3: Autostart.** Add the `homelab-autostart` user oneshot (`RemainAfterExit=yes`, `WantedBy=default.target`, calls `homelab-ctl` or an inline loop over the four ids honoring markers; check how sd-switch treats it and set `X-RestartIfChanged=false` if it restarts on change).
- [ ] **Step 4: Backup.** In `backup.nix` add `/var/lib/mc-horror` to `paths`, excludes for `logs` and `crash-reports`, and extend `prepare`/`cleanup`: prepare writes `save-off` then `save-all flush` to `/run/user/<krane uid>/minecraft-server.stdin` when the unit is active (poll the server log for `Saved the game`, 60 s cap, never fail the job); cleanup writes `save-on` when active. Update the header comment.
- [ ] **Step 5: Verify evaluation.** `nix flake check` and `nix eval .#nixosConfigurations.taragarmr.config.home-manager.users.krane.systemd.user.services --apply builtins.attrNames` (adjust the attribute path to the flake's output name). Expected: exit 0; the list contains the four units and `homelab-autostart`.
- [ ] **Step 6: Commit** `git add hosts/taragarmr pkgs modules && git commit -m "run homelab game servers as independent user units"`.

### Task 4: Desktop ssh alias

**Files:**
- Create: `modules/home/desktop/homelab-ssh.nix`; Modify: `modules/home/desktop/default.nix` (imports)

- [ ] **Step 1: Write the module** with `programs.ssh.matchBlocks.homelab-panel` per Global Constraints, using `wg0.hub.ip` from `lib/wireguard.nix` the way `cli.nix` does.
- [ ] **Step 2: Verify** `nix eval .#nixosConfigurations.tarmantria.config.home-manager.users.krane.programs.ssh.matchBlocks.homelab-panel.hostname` (path adjusted to the flake) prints the hub address, and the same attribute is absent for `taragarmr`. `nix flake check` exits 0.
- [ ] **Step 3: Commit** `git add modules/home/desktop && git commit -m "add homelab panel ssh alias"`.

### Task 5: ii singleton, tab and pill

**Files:** per File Structure (all in `<ii>`).

**Interfaces:**
- Consumes: Task 2 functions via `import "homelab.js" as HL`; `ssh homelab-panel homelab-ctl <verb> [id]`.
- Produces: singleton `Homelab` with `active`, `status`, `pings`, `pill` (`HL.pillState`), `error`, `busy`, `run(verb, id)`; `GlobalStates.sidebarLeftTab: string`.

- [ ] **Step 1: `Homelab.qml`** shaped like `ClaudeAgents.qml`: ssh `Process` (argv array from a fixed verb/id table, 15 s kill timeout treated as unreachable), parallel `ping -c1 -W1` per `wg0.sshServers` address (read the addresses from a Config option or a small JSON the Nix side writes; the builder picks the way that survives ii's config wipe and notes it), poll cadence and busy rule per Global Constraints.
- [ ] **Step 2: Tab.** `Homelab.qml` (header with host ping dots and backup ages, a `ServerRow` per id: dot, name, state, uptime, memory, players, menu from `HL.buttons`, confirm dialog from `HL.needsConfirm`, the SPT row note about headless clients); wire into `SidebarLeftContent.qml` (tab entry by name, `Component`, `Binding` for `Homelab.active`, the placeholder condition, the icon-picker rule); `Config.qml` `sidebar.homelab.enable`.
- [ ] **Step 3: Pill** next to `Resources` in `BarContent.qml` with a popup modelled on `ResourcesPopup`; click sets `GlobalStates.sidebarLeftTab = "homelab"` and opens the sidebar.
- [ ] **Step 4: Verify by eye** with the clone's ii (`qs -p <ii>`, assumed to work): pill colours for ok/warn/unknown (stop the alias with a bad host to get unknown), tab rows, button sets per state, confirm dialog with a player connected if possible.

### Task 6: Series, docs, verification

- [ ] **Step 1:** commit the Task 5 files in the clone on the `krane` tip, `git commit -m "homelab: add the pill and the left-sidebar tab"`, `git tag krane/13-homelab`.
- [ ] **Step 2:** export every series (block in `docs/II-INTEGRATION.md`); expect a new `patches/ii/13-homelab/0001-*.patch` and no other diff.
- [ ] **Step 3:** docs: add `13-homelab` and a short section to `docs/II-INTEGRATION.md` including the test commands `bash scripts/tests/homelab-ctl-test.sh` and `node scripts/ii-agents/test-homelab.mjs [<ii root>]`.
- [ ] **Step 4:** `bash scripts/lint.sh` and `nix flake check`. Expected: exit 0.
- [ ] **Step 5:** commit `git add patches/ii docs/II-INTEGRATION.md && git commit -m "add the homelab pill and tab to the sidebar"`.
- [ ] **Step 6: Ask the user to run the switches**: taragarmr twice (warn: it disconnects Minecraft players, restarts the SPT units and removes the `minecraft` system user's service), then a desktop twice. Then check by eye: every button in every state, SPT shows "starting" until port 6969 answers, a taragarmr reboot with one server disabled leaves it down, the stdin console works at `$XDG_RUNTIME_DIR/minecraft-server.stdin`, `systemctl start restic-backups-default` logs `save-off`, `save-all flush`, `save-on`. Do not run switches yourself.

### Task 7: Close out (after verification, final review and the user's approval)

- [ ] **Step 1:** delete this plan and `docs/superpowers/specs/2026-12-02-homelab-panel-design.md`; commit `remove homelab panel plan and spec`.
