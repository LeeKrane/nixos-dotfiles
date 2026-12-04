# ssh alias for the ii homelab panel: homelab-ctl on the WireGuard hub, fast failure, shared connection.
{ kraneUser, ... }:
let
  inherit (import ../../../lib/wireguard.nix) wg0;
in
{
  programs.ssh.settings.homelab-panel = {
    HostName = wg0.hub.ip;
    User = kraneUser.name;
    BatchMode = "yes";
    ConnectTimeout = 3;
    ServerAliveInterval = 5;
    ServerAliveCountMax = 2;
    ControlMaster = "auto";
    ControlPersist = "5m";
    ControlPath = "/run/user/%i/homelab-panel-%C";
  };
}
