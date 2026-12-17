{
  config,
  lib,
  pkgs,
  ...
}:
let
  user = config.krane.user.name;
  dataDir = "${config.users.users.${user}.home}/rust-server";
  install = pkgs.writeShellApplication {
    name = "rust-server-install";
    runtimeInputs = [
      pkgs.steamcmd
      pkgs.curl
      pkgs.gnutar
      pkgs.gzip
      pkgs.coreutils
    ];
    text = ''
      mkdir -p ${dataDir}
      steamcmd +force_install_dir ${dataDir} +login anonymous +app_update 258550 +quit
      curl -fsSL https://github.com/CarbonCommunity/Carbon/releases/download/production_build/Carbon.Linux.Release.tar.gz | tar xz -C ${dataDir}
      [ -s ${dataDir}/rcon.pass ] || (umask 077 && head -c 12 /dev/urandom | od -An -tx1 | tr -d " \n" >${dataDir}/rcon.pass)
    '';
  };
  start = pkgs.writeShellApplication {
    name = "rust-server-start";
    runtimeInputs = [
      pkgs.steam-run
      pkgs.bash
    ];
    text = ''
      cd ${dataDir}
      exec steam-run bash carbon.sh -batchmode -nographics -logfile - \
        +server.identity krane +server.hostname taragarmr \
        +server.worldsize 3000 +server.seed 4242 +server.maxplayers 10 \
        +server.port 28015 +server.queryport 28017 +app.port -1 \
        +rcon.ip 127.0.0.1 +rcon.port 28016 +rcon.web 1 +rcon.password "$(<rcon.pass)" \
        +server.secure 0 +server.eac 0 +server.encryption 0
    '';
  };
in
{
  systemd.tmpfiles.rules =
    map (d: "d ${dataDir}/${d} 0700 ${user} ${config.users.users.${user}.group} - -")
      [
        ""
        "server"
        "carbon"
      ];
  home-manager.users.${user}.systemd.user.services.rust-server = {
    Unit.Description = "Rust dedicated server with Carbon, no EAC (UDP 28015)";
    Service = {
      Type = "simple";
      ExecStartPre = lib.getExe install;
      ExecStart = lib.getExe start;
      Restart = "on-failure";
      RestartSec = 30;
      MemoryHigh = "10G";
      MemoryMax = "12G";
      TimeoutStartSec = "1h";
      TimeoutStopSec = 120;
    };
  };
  networking.firewall.interfaces.wg1.allowedUDPPorts = [
    28015
    28017
  ];
}
