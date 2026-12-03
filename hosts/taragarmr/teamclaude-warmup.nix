# Per-account 5-hour window warm-up for TeamClaude seats; design in docs/superpowers (removed once shipped).
{ config, pkgs, ... }:
{
  home-manager.users.${config.krane.user.name}.systemd.user.services.teamclaude-warmup = {
    Unit = {
      Description = "TeamClaude per-account window warm-up";
      After = [ "teamclaude.service" ];
      PartOf = [ "teamclaude.service" ];
      BindsTo = [ "teamclaude.service" ];
    };
    Service = {
      ExecStart = "${pkgs.teamclaude-warmup}/bin/teamclaude-warmup";
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
