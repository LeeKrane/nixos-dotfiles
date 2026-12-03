{
  config,
  lib,
  pkgs,
  hostName,
  ...
}@args:
let
  hostSecrets = import ../../lib/host-secrets.nix { inherit lib hostName; };
  wgIp = (import ../../lib/wireguard.nix).wg0.hub.ip;
in
{
  config = lib.mkIf (args.forceTeamclaudeSync or false || hostSecrets.hasSection "teamclaude-sync") {
    systemd.services.teamclaude-quota-sync-hub = {
      description = "TeamClaude quota sync hub";
      wantedBy = [ "multi-user.target" ];
      after = [ "wg-quick-wg0.service" ];
      wants = [ "wg-quick-wg0.service" ];
      unitConfig.StartLimitIntervalSec = 0;
      environment = {
        TQS_TOKEN_FILE = "%d/token";
        TQS_STATE_FILE = "/var/lib/teamclaude-quota-sync/state.json";
        TQS_LISTEN_HOST = wgIp;
        TQS_LISTEN_PORT = "37880";
      };
      serviceConfig = {
        ExecStart = "${pkgs.teamclaude-quota-sync}/bin/teamclaude-quota-sync hub";
        DynamicUser = true;
        StateDirectory = "teamclaude-quota-sync";
        LoadCredential = "token:${config.sops.secrets."teamclaude-sync/token".path}";
        Restart = "always";
        RestartSec = 5;
      };
    };

    networking.firewall.interfaces.wg0.allowedTCPPorts = [ 37880 ];
  };
}
