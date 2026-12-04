# Horror modpack server (Fabric 26.3, Java 25); data in /var/lib/mc-horror, installed once from the
# mrpack there. Runs as krane's home-manager user service minecraft-server (manual start through
# homelab-ctl or the homelab panel, autostart by marker like the SPT units). Console: write
# commands to $XDG_RUNTIME_DIR/minecraft-server.stdin (a FIFO held by minecraft-server.socket).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  user = config.krane.user.name;
  dataDir = "/var/lib/mc-horror";
  mrpack = "mc-horror-0.2.1.mrpack";
  serverProperties = ''
    white-list=true
    enforce-whitelist=true
    online-mode=true
  '';

  # The old module linked eula.txt into the Nix store, which can be garbage-collected.
  install = pkgs.writeShellScript "minecraft-server-install" ''
    set -eu
    rm -f eula.txt
    printf 'eula=true\n' > eula.txt
    if [ ! -f server.jar ]; then
      [ -f ${mrpack} ] || { echo "copy ${mrpack} to ${dataDir} first" >&2; exit 1; }
      ${lib.getExe pkgs.mrpack-install} ${mrpack} --server-dir . --server-file server.jar
      [ -f server.properties ] || printf '%s' ${lib.escapeShellArg serverProperties} > server.properties
      echo "Install complete."
    fi
  '';

  stop = pkgs.writeShellScript "minecraft-server-stop" ''
    echo stop > "$XDG_RUNTIME_DIR/minecraft-server.stdin"
    while kill -0 "$1" 2>/dev/null; do sleep 1; done
  '';
in
{
  services.minecraft-server.enable = false;

  systemd.tmpfiles.rules = [ "Z ${dataDir} - ${user} ${config.users.users.${user}.group} - -" ];

  home-manager.users.${user}.systemd.user = {
    sockets.minecraft-server = {
      Unit = {
        Description = "Minecraft server console";
        BindsTo = [ "minecraft-server.service" ];
      };
      Socket = {
        ListenFIFO = "%t/minecraft-server.stdin";
        FlushPending = true;
        RemoveOnStop = true;
      };
    };

    services.minecraft-server = {
      Unit = {
        Description = "Horror modpack Minecraft server";
        Requires = [ "minecraft-server.socket" ];
        After = [ "minecraft-server.socket" ];
      };
      Service = {
        Type = "simple";
        WorkingDirectory = dataDir;
        ExecStartPre = "${install}";
        ExecStart = "${pkgs.jdk25_headless}/bin/java -Xms1G -Xmx6500M -jar server.jar nogui";
        ExecStop = "${stop} $MAINPID";
        StandardInput = "socket";
        StandardOutput = "journal";
        StandardError = "journal";
        Restart = "always";
        MemoryMax = "8G";
        TimeoutStartSec = 600;
        TimeoutStopSec = 120;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ dataDir ];
        UMask = "0077";
      };
    };
  };

  networking.firewall = {
    allowedTCPPorts = [ 25565 ];
    allowedUDPPorts = [ 24454 ];
  };
}
