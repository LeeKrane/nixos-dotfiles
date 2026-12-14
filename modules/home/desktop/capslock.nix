# Triggers ii's CapsLock service (patches/ii/14-capslock) on every Caps_Lock release, locked screen
# included. transparent keeps the key toggling caps; krane.hypr.binds has no locked/release flags.
{ ... }:
{
  krane.hypr.extraKeybindsLua = ''
    hl.bind("Caps_Lock", hl.dsp.global("quickshell:capsLockChanged"),
        { ignore_mods = true, transparent = true, locked = true, release = true })
  '';
}
