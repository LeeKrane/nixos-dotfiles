{ pkgs }:
let
  ani-cli-launcher = pkgs.callPackage ./ani-cli-launcher/package.nix { };
in
{
  inherit ani-cli-launcher;
  ani-cli-launcher-sign = ani-cli-launcher.sign;

  caveman-cli = pkgs.callPackage ./caveman-cli/package.nix { };
  codegraph = pkgs.callPackage ./codegraph/package.nix { };
  claude-code = pkgs.callPackage ./claude-code/package.nix { };
  claude-desktop = pkgs.callPackage ./claude-desktop/package.nix {
    claude-code = pkgs.callPackage ./claude-desktop/teamclaude-cli.nix { };
    commandLineArgs = "--password-store=gnome-libsecret";
  };
  krane-ii-settings = pkgs.callPackage ./krane-ii-settings { };

  anydoc = pkgs.callPackage ./anydoc/package.nix { };
  flake-update-notify = pkgs.callPackage ./flake-update-notify { };
  heuristiclab = pkgs.callPackage ./heuristiclab/package.nix { };
  homelab-ctl = pkgs.callPackage ./homelab-ctl { };
  mrpack-install = pkgs.callPackage ./mrpack-install/package.nix { };
  plymouth-lone = pkgs.callPackage ./plymouth-lone { };
  proton-drive-mount = pkgs.callPackage ./proton-drive-mount { };
  server-upgrade = pkgs.callPackage ./server-upgrade { };
  skillspector = pkgs.callPackage ./skillspector/package.nix { };
  teamclaude = pkgs.callPackage ./teamclaude/package.nix { };
  teamclaude-quota-sync = pkgs.callPackage ./teamclaude-quota-sync { };
  teamclaude-warmup = pkgs.callPackage ./teamclaude-warmup { };
  voicestudio = pkgs.callPackage ./voicestudio/package.nix { };
}
