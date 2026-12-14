{ ... }:
{
  krane.hypr.extraKeybindsLua = ''
    hl.bind("Caps_Lock", hl.dsp.global("quickshell:capsLockChanged"),
        { ignore_mods = true, transparent = true, locked = true, release = true })
  '';
}
