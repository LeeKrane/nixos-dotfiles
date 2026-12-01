# Horror modpack server (Fabric 26.3, Java 25); data in /var/lib/mc-horror, installed once from the mrpack there.
{ lib, pkgs, ... }:
let
  dataDir = "/var/lib/mc-horror";
  mrpack = "mc-horror-0.2.1.mrpack";
  serverProperties = ''
    white-list=true
    enforce-whitelist=true
    online-mode=true
  '';

  launcher = pkgs.writeShellScriptBin "minecraft-server" ''
    exec ${pkgs.jdk25_headless}/bin/java "$@" -jar server.jar nogui
  '';
in
{
  services.minecraft-server = {
    enable = true;
    eula = true;
    inherit dataDir;
    package = launcher // {
      pname = "minecraft-server";
      version = "26.3";
    };
    jvmOpts = "-Xms1G -Xmx6500M";
  };

  systemd.services.minecraft-server = {
    serviceConfig = {
      MemoryMax = "8G";
      TimeoutStartSec = 600;
    };
    preStart = lib.mkAfter ''
      if [ ! -f server.jar ]; then
        [ -f ${mrpack} ] || { echo "copy ${mrpack} to ${dataDir} first" >&2; exit 1; }
        ${lib.getExe pkgs.mrpack-install} ${mrpack} --server-dir . --server-file server.jar
        [ -f server.properties ] || printf '%s' ${lib.escapeShellArg serverProperties} > server.properties
        echo "Install complete."
      fi
    '';
  };

  networking.firewall = {
    allowedTCPPorts = [ 25565 ];
    allowedUDPPorts = [ 24454 ];
  };
}
