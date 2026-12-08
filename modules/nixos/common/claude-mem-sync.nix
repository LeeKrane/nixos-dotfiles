{
  config,
  lib,
  pkgs,
  hostName,
  ...
}@args:
let
  hostSecrets = import ../../../lib/host-secrets.nix { inherit lib hostName; };
  user = config.krane.user.name;
  merge = pkgs.writeShellApplication {
    name = "claude-mem-sync-settings";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      dir=$(dirname "$SETTINGS")
      install -d -m 700 "$dir"
      [ -s "$SETTINGS" ] || echo '{}' > "$SETTINGS"
      tmp=$(mktemp "$dir/.settings.XXXXXX")
      jq --rawfile t "$TOKEN_FILE" --arg u ${user} '. + {
        CLAUDE_MEM_CLOUD_SYNC_TOKEN: ($t | rtrimstr("\n")),
        CLAUDE_MEM_CLOUD_SYNC_USER_ID: $u,
        CLAUDE_MEM_CLOUD_SYNC_HUB_URL: "https://cmem.krane.dev:37878",
        CLAUDE_MEM_CLOUD_SYNC_WS: "false"
      }' "$SETTINGS" > "$tmp"
      chmod 600 "$tmp"
      mv "$tmp" "$SETTINGS"
    '';
  };
in
{
  config = lib.mkIf (args.forceClaudeMemSync or false || hostSecrets.hasSection "claude-mem-sync") {
    sops.secrets."claude-mem-sync/token" = {
      owner = user;
      mode = "0400";
      restartUnits = [ "claude-mem-sync.service" ];
    };

    systemd.services.claude-mem-sync = {
      description = "Write the claude-mem cloud sync settings from sops";
      wantedBy = [ "multi-user.target" ];
      environment = {
        SETTINGS = "${config.users.users.${user}.home}/.claude-mem/settings.json";
        TOKEN_FILE = config.sops.secrets."claude-mem-sync/token".path;
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = user;
        ExecStart = lib.getExe merge;
      };
    };
  };
}
