# Caps Lock indicator (bar and lock screen)

## Intent

ii shows no sign that Caps Lock is on. Show one in the bar and on the lock screen, update it on the keypress, and never show "off" while a keyboard would type capitals.

## Goals

- Bar (horizontal and vertical): a `keyboard_capslock` Material Symbol, visible only while caps is on, in both `bar.iconPopouts` modes.
- Lock screen: the same icon plus "Caps Lock on" above the password field, only while caps is on.
- It updates on the key press, from any keyboard, also while locked, with no polling.

## Non-goals

- No click action, popout, sound or setting. No Num Lock or Scroll Lock indicator.
- No waffle bar or waffle lock changes. With `lock.useHyprlock` on, ii's lock never runs and hyprlock keeps its own caps label.
- Not fixing Hyprland's per-keyboard caps drift (see Constraints).

## Constraints (measured on tarmantria, Hyprland 0.57.2, two keyboards)

- Hyprland keeps a caps state per keyboard. After toggling from alternating keyboards, the flags in `hyprctl -j devices` disagree: one keyboard can read "on" while the others read off. The `::capslock` LEDs follow only the last-pressed keyboard, whose flag `hyprctl` already reports, so the LEDs add nothing.
- A bind on `Caps_Lock` with `release`, `transparent`, `locked` and `ignore_mods` fires for every keyboard, also while locked, and the key still toggles caps. A read 20 ms after release already shows the new state.
- Hyprland emits no event on a caps toggle, so a keypress trigger is the only non-polling option.

## Approaches

1. **Keypress bind, then read the state (chosen).** A `global` bind triggers a Quickshell `GlobalShortcut`; the service waits 20 ms and reads the real state. Every trigger re-reads, so it cannot drift from Hyprland's state.
2. Poll `hyprctl` every 250 ms. Rejected: delay, constant work.
3. Qt key events in the bar and lock surface. Rejected: the bar never has keyboard focus.

## Design

**State:** `on` if any keyboard in `hyprctl -j devices` has `capsLock: true`, i.e. some keyboard would type capitals. Cost: caps toggled from one keyboard leaves another keyboard's flag set, and the indicator stays on until caps is pressed on that keyboard too.

**Hyprland side (dotfiles):** one bind, rendered into `custom/keybinds.lua`, in a module every desktop host imports (the one that wires ii, `illogical-impulse.nix`, if all desktop hosts import it; else a new shared module):

```lua
hl.bind("Caps_Lock", hl.dsp.global("quickshell:capsLockChanged"),
    { ignore_mods = true, transparent = true, locked = true, release = true })
```

`krane.hypr.binds` has no `locked`, `release` or `transparent` flags, so it goes in `krane.hypr.extraKeybindsLua`. That option's description says "helper functions" only; update it in the same change to also allow raw binds.

**Shell side (new patch series `patches/ii/14-capslock`, cut on top of 13):**

- `services/CapsLock.qml`, a singleton: `property bool active`; a `GlobalShortcut` `capsLockChanged` (no `appid`, like the existing ones) whose `onPressed` restarts a 20 ms `Timer`; the timer runs `["hyprctl","-j","devices"]` through a `Process` and sets `active` from the parsed result. A trigger while the process still runs sets a rerun flag so the last press is never skipped (pattern: `snapshotRerun` in `modules/ii/lock/Lock.qml`). The same refresh runs at startup and on `GlobalStates.screenLockedChanged` (Connections, like `LockScreen.qml`), so presses while the shell was down or before locking do not leave stale state. A failed read keeps the last value.
- Bar: one ungated `Revealer` next to `HyprlandXkbIndicator` in `BarContent.qml` and the same in `VerticalBarContent.qml`. That indicator row is shown in both `iconPopouts` modes, so no `popoutIconsRow` entry (that would show it twice, and its items open popouts).
- Lock: `LockSurface.qml`, icon and text above the password field (`mainIsland` is anchored to the screen bottom, so there is no room below), bound to `CapsLock.active`. Every screen has a lock surface and non-prompt screens are at opacity 0, so nothing extra is needed for the prompt monitor.

**Docs:** a `14-capslock` section and the series list in `docs/II-INTEGRATION.md`.

## Left to the builder

Exact bar spacing and color (match the mute icon), the lock text and icon layout (my call: above the field), and how to apply the series locally to test.

## Verification

Press caps on each keyboard (also alternating), with the bar in both `iconPopouts` modes and on the lock screen. The icon appears or disappears within a frame or two.
