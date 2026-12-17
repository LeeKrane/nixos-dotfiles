# GUI applications. flameshot is absent: ii ships hyprshot, already wired into its keybinds.
# Out of scope: jetbrains-toolbox, kate, android-studio, audacity, brave, thunderbird,
# notesnook, alpaca, gnome-clocks, super-productivity, Hytale Launcher, DaVinci Resolve,
# VirtualBox.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  awakened-poe-trade = pkgs.awakened-poe-trade.override {
    # Electron 44+ makes clipboard calls async, which breaks APT's price check; 43 is the
    # newest that keeps them synchronous. APT's overlay is X11-only, hence XWayland.
    electron = pkgs.electron_43-bin;
    commandLineArgs = [ "--ozone-platform=x11" ];
  };
in
{
  home.packages =
    with pkgs;
    [
      # Browsers
      firefox
      ungoogled-chromium

      # Editors / IDEs
      vscodium
      zed-editor
      code-cursor
      pycharm
      jetbrains.idea # Scala plugin from its Marketplace; sbt/JDK from dev.nix

      # File manager
      kdePackages.dolphin
      kdePackages.kio-extras
      kdePackages.qtsvg
      kdePackages.ark
      # ii themes Qt through ~/.config/kdeglobals, which only the "kde" platform theme reads.
      # lib/mk-host.nix patches illogical-flake to keep QT_QPA_PLATFORMTHEME=kde.
      kdePackages.plasma-integration
      darkly
      kdePackages.breeze-icons

      # Media
      qview
      obs-studio
      vlc
      mpv
      spotify
      losslesscut
      shotcut
      upscaler
      voicestudio

      # Comms
      vesktop

      # Vault syncs through the Self-hosted LiveSync plugin, configured in-app (its config holds
      # the CouchDB credentials).
      obsidian

      onlyoffice-desktopeditors

      # Networking / downloads
      qbittorrent
      proton-vpn
      rclone
      yad # used by scripts/proton-drive-rclone-mount.sh

      # System / misc utilities
      mission-center
      cartridges
      keypunch
      keymapp

      # Path of Exile
      awakened-poe-trade
      # Runtime for Path of Building Community; fetches PoB's Lua sources itself on first start.
      rusty-path-of-building
    ]
    ++ [
      # Third-party flake (input zen-browser), not nixpkgs.
      inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];

  xdg.mimeApps =
    let
      zen = "zen-beta.desktop";
      imageTypes = [
        "image/png"
        "image/jpeg"
        "image/gif"
        "image/webp"
        "image/bmp"
        "image/tiff"
        "image/avif"
        "image/heic"
        "image/jxl"
        "image/svg+xml"
        "image/x-icon"
      ];
      videoTypes = [
        "video/mp4"
        "video/x-matroska"
        "video/webm"
        "video/quicktime"
        "video/x-msvideo"
        "video/mpeg"
        "video/ogg"
        "video/x-flv"
        "video/3gpp"
        "video/mp2t"
        "video/x-m4v"
      ];
    in
    {
      enable = true;
      defaultApplications =
        lib.genAttrs imageTypes (_: "com.interversehq.qView.desktop")
        // lib.genAttrs videoTypes (_: "mpv.desktop")
        // {
          "inode/directory" = "org.kde.dolphin.desktop";
          "x-scheme-handler/http" = zen;
          "x-scheme-handler/https" = zen;
          "x-scheme-handler/about" = zen;
          "x-scheme-handler/unknown" = zen;
          "text/html" = zen;
          "application/xhtml+xml" = zen;
        };
    };

  # Vesktop has no global shortcuts on Wayland: forward Discord's in-app toggles
  # (Ctrl+Shift+M mute, Ctrl+Shift+D deafen) to its window without focusing it.
  # A throwaway Shift first absorbs Vesktop's double fire on its first shortcut after launch.
  krane.hypr.binds =
    let
      toVesktop = key: ''
        function()
          hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = "Shift_L", window = "class:vesktop" }))
          hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL SHIFT", key = "${key}", window = "class:vesktop" }))
        end'';
    in
    [
      {
        keys = "F6";
        action = toVesktop "M";
        description = "Vesktop: Toggle mute";
      }
      {
        keys = "F7";
        action = toVesktop "D";
        description = "Vesktop: Toggle deafen";
      }
    ];

  home.sessionVariables.BROWSER = "zen-beta";
}
