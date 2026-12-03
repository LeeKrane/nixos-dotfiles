{
  config,
  lib,
  pkgs,
  hostName,
  ...
}@args:
let
  hostSecrets = import ../../../lib/host-secrets.nix { inherit lib hostName; };
in
{
  config = lib.mkIf (args.forceTeamclaudeSync or false || hostSecrets.hasSection "teamclaude-sync") {
    sops.secrets."teamclaude-sync/token" = {
      owner = config.krane.user.name;
      mode = "0400";
    };

    home-manager.users.${config.krane.user.name}.systemd.user.services.teamclaude-quota-sync = {
      Unit = {
        Description = "TeamClaude quota sync agent";
        After = [ "teamclaude.service" ];
        PartOf = [ "teamclaude.service" ];
        BindsTo = [ "teamclaude.service" ];
      };
      Service = {
        ExecStart = "${pkgs.teamclaude-quota-sync}/bin/teamclaude-quota-sync agent";
        Environment = [
          "TQS_HUB_URL=http://${(import ../../../lib/wireguard.nix).wg0.hub.ip}:37880"
          "TQS_TOKEN_FILE=${config.sops.secrets."teamclaude-sync/token".path}"
          "TQS_HOST=${hostName}"
        ];
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
