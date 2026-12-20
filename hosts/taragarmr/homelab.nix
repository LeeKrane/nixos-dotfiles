# homelab-ctl and the homelab panel start, stop and mark the game servers and the player VPN
# wg1. The id list lives in scripts/homelab-ctl.sh. At login homelab-autostart starts every id
# without an off-marker (~/.local/state/homelab-ctl/off/<id>).
{
  config,
  pkgs,
  ...
}:
let
  user = config.krane.user.name;
in
{
  users.users.${user}.linger = true;

  security.sudo.extraRules = [
    {
      users = [ user ];
      commands =
        map
          (verb: {
            command = "/run/current-system/sw/bin/systemctl --no-block ${verb} wg-quick-wg1.service";
            options = [ "NOPASSWD" ];
          })
          [
            "start"
            "stop"
            "restart"
          ];
    }
  ];

  home-manager.users.${user} = {
    home.packages = [ pkgs.homelab-ctl ];

    systemd.user.services.homelab-autostart = {
      Unit = {
        Description = "Start the homelab units that are not disabled";
        # A switch must not start servers that were stopped without being disabled.
        X-RestartIfChanged = false;
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        Environment = [ "PATH=/run/wrappers/bin" ];
        ExecStart = "${pkgs.homelab-ctl}/bin/homelab-ctl autostart";
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
