# Caps Lock Indicator Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show a Caps Lock indicator in the ii bar (horizontal and vertical) and on the ii lock screen, updated on the keypress.

**Architecture:** A Hyprland `Caps_Lock` bind triggers a Quickshell `GlobalShortcut`; a `CapsLock` singleton waits 20 ms, reads `hyprctl -j devices` and sets `active` if any keyboard has `capsLock: true`. Bar and lock surface bind to `CapsLock.active`.

**Tech Stack:** Nix/home-manager (`krane.hypr`), Hyprland 0.57 Lua config, Quickshell QML, `git format-patch` series.

**Spec:** `docs/superpowers/specs/2026-12-14-capslock-indicator-design.md`

## Global Constraints

- Delay between key release and read: 20 ms. No polling.
- Bind flags exactly: `ignore_mods = true, transparent = true, locked = true, release = true`; global name `quickshell:capsLockChanged`; no `appid`.
- Icon: Material Symbol `keyboard_capslock`. Lock text: "Caps Lock on" (through `Translation.tr`, like the neighboring strings).
- Series `patches/ii/14-capslock`, cut on top of `13-homelab`; commit messages: subject line only, lowercase verb, no attribution.
- Work on `main` in the dotfiles repo; no branch or worktree. No comments in new code beyond one-line allowed kinds.

## Review Focus

- Shell starts with caps already on: icon shows without a keypress.
- Caps pressed while locked, then unlock: bar shows the right state (refresh on `GlobalStates.screenLockedChanged`).
- Two presses within the 20 ms/process window: last press still read (rerun flag).
- `hyprctl` fails or prints invalid JSON: last value kept, no error loop.
- Caps on from one keyboard, off from the other: indicator stays on until the first keyboard's flag clears (documented cost, not a bug).

---

### Task 1: Hyprland bind (dotfiles)

**Files:**
- Modify: `modules/home/desktop/illogical-impulse.nix` (set `krane.hypr.extraKeybindsLua` with the bind; confirm every desktop host imports this module via `modules/home/desktop/default.nix`, else create `modules/home/desktop/capslock.nix` and import it there)
- Modify: `modules/home/desktop/hypr-config.nix:473-479` (`extraKeybindsLua` description: helper functions and raw binds that need flags `binds` lacks)

**Interfaces:**
- Produces: Hyprland global shortcut `quickshell:capsLockChanged`, consumed by Task 2.

- [ ] **Step 1:** Add to `krane.hypr.extraKeybindsLua`:

```lua
hl.bind("Caps_Lock", hl.dsp.global("quickshell:capsLockChanged"),
    { ignore_mods = true, transparent = true, locked = true, release = true })
```

- [ ] **Step 2:** Update the option description in `hypr-config.nix`.
- [ ] **Step 3:** Build the desktop host's home config (command in `docs/VERIFY.md`) and grep the rendered `custom/keybinds.lua` for `capsLockChanged`. Expected: build passes, one match.
- [ ] **Step 4:** Commit: `git commit -m "add caps lock global bind"`.

### Task 2: CapsLock service and bar indicator (patch 0001)

**Files** (in `~/src/dots-hyprland`, branch `krane`; if missing, set it up per `docs/II-INTEGRATION.md` Workflow):
- Create: `dots/.config/quickshell/ii/services/CapsLock.qml`
- Modify: `dots/.config/quickshell/ii/modules/ii/bar/BarContent.qml` (near `HyprlandXkbIndicator`, ~:295) and `.../modules/ii/verticalBar/VerticalBarContent.qml` (~:316)

**Interfaces:**
- Produces: singleton `CapsLock` with `property bool active` (import `qs.services`).
- Consumes: global shortcut from Task 1.

- [ ] **Step 1:** Create `CapsLock.qml`: `pragma Singleton`; `active`; `GlobalShortcut { name: "capsLockChanged"; onPressed: refreshTimer.restart() }`; `Timer { id: refreshTimer; interval: 20; onTriggered: root.refresh() }`; `function refresh()` runs `Process { command: ["hyprctl","-j","devices"] }` via `StdioCollector`; if the process is running, set `rerun = true` instead (pattern: `snapshotRerun` in `modules/ii/lock/Lock.qml:98-110`); on finish parse JSON in try/catch and set `active = keyboards.some(k => k.capsLock)`, keeping the old value on any failure. `Component.onCompleted` calls `refresh()`; `Connections { target: GlobalStates; function onScreenLockedChanged() { root.refresh() } }`.
- [ ] **Step 2:** In both bar files add an ungated `Revealer` immediately before `HyprlandXkbIndicator` (same shape as the mic-off Revealer, `reveal: CapsLock.active`, `MaterialSymbol` `keyboard_capslock`, same size and color as the mute icon). No `popoutIconsRow` entry.
- [ ] **Step 3:** Copy the three files into `~/.config/quickshell/ii/` (Quickshell hot-reloads; the copy is overwritten at the next switch). Ask the user to press caps on each keyboard, in both `bar.iconPopouts` modes. Expected: icon appears and disappears at once, state matches typing. Also check: caps on, then `qs` restart, icon shows at startup; a bad read (run with `PATH` lacking `hyprctl`) keeps the last value.
- [ ] **Step 4:** `git commit -m "bar: add caps lock indicator"` in the clone.

### Task 3: Lock screen indicator (patch 0002)

**Files:**
- Modify: `dots/.config/quickshell/ii/modules/ii/lock/LockSurface.qml`

**Interfaces:**
- Consumes: `CapsLock.active` from Task 2.

- [ ] **Step 1:** Add an icon + `Translation.tr("Caps Lock on")` row above the password field (`mainIsland` is anchored to the screen bottom with `bottomMargin: 20`, so no room below), visible only when `CapsLock.active`. Match the style of the neighboring `leftIsland` text.
- [ ] **Step 2:** Copy the file into `~/.config/quickshell/ii/`, lock, press caps twice on each keyboard. Expected: text appears and disappears; unlock with caps off; the bar still agrees.
- [ ] **Step 3:** `git commit -m "lock: add caps lock indicator"`.

### Task 4: Export, docs, final check

**Files:**
- Create: `patches/ii/14-capslock/*.patch` (export per the Workflow section: tag `krane/14-capslock`, run the export loop)
- Modify: `docs/II-INTEGRATION.md` (series list at the "Backported fork fixes" intro; new `### 14-capslock` section after `13-homelab`: bind, service, where it shows, the per-keyboard drift cost, hyprlock untouched, drop when pinned ii has one)

- [ ] **Step 1:** Tag and export; `git status` shows only `patches/ii/14-capslock/` new (other series unchanged).
- [ ] **Step 2:** Edit the docs.
- [ ] **Step 3:** Build the desktop host config; expected: passes with the patches applied.
- [ ] **Step 4:** Commit: `git commit -m "add caps lock indicator patch series"`. Ask the user to switch and repeat the Task 2/3 checks on the real build.
- [ ] **Step 5 (after the user's approval, after verification and final review):** delete this plan and its spec, commit: `git commit -m "remove caps lock indicator plan and spec"`.
