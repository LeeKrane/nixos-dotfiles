{
  config,
  lib,
  pkgs,
  ...
}:
let
  user = config.krane.user.name;
  home = config.users.users.${user}.home;
  dataDir = "${home}/ark-server";
  steamcmdDir = "${dataDir}/Engine/Binaries/ThirdParty/SteamCMD/Linux";
  dynamicDir = "${dataDir}/dynamic";
  dynamicPort = "27080";
  install = pkgs.writeShellApplication {
    name = "ark-server-install";
    runtimeInputs = [
      pkgs.steamcmd
      pkgs.curl
      pkgs.gnutar
      pkgs.gzip
      pkgs.coreutils
    ];
    text = ''
      mkdir -p ${steamcmdDir}
      steamcmd +force_install_dir ${dataDir} +login anonymous +app_update 376030 +quit
      [ -x ${steamcmdDir}/steamcmd.sh ] || curl -fsSL https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz | tar xz -C ${steamcmdDir}
      ln -sfn ${home}/.local/share/Steam/Steamapps ${steamcmdDir}/steamapps
      [ -s ${dataDir}/admin.pass ] || (umask 077 && head -c 12 /dev/urandom | od -An -tx1 | tr -d " \n" >${dataDir}/admin.pass)
      mkdir -p ${dynamicDir}
      [ -s ${dynamicDir}/dynamicconfig.ini ] || echo TamingSpeedMultiplier=5 >${dynamicDir}/dynamicconfig.ini
    '';
  };
  start = pkgs.writeShellApplication {
    name = "ark-server-start";
    runtimeInputs = [
      pkgs.steam-run
      pkgs.darkhttpd
    ];
    text = ''
      cd ${dataDir}/ShooterGame/Binaries/Linux
      darkhttpd ${dynamicDir} --addr 127.0.0.1 --port ${dynamicPort} --default-mimetype text/plain &
      exec steam-run ./ShooterGameServer \
        "Ragnarok?listen?Port=7777?QueryPort=27015?RCONEnabled=True?RCONPort=27020?CustomDynamicConfigUrl=\"http://127.0.0.1:${dynamicPort}/dynamicconfig.ini\"?ServerAdminPassword=$(<${dataDir}/admin.pass)" \
        -server -log -automanagedmods -NoBattlEye -UseDynamicConfig
    '';
  };
in
{
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0700 ${user} ${config.users.users.${user}.group} - -"
  ];
  home-manager.users.${user}.systemd.user.services.ark-server = {
    Unit = {
      Description = "ARK: Survival Evolved dedicated server, Ragnarok, no BattlEye (UDP 7777)";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "simple";
      ExecStartPre = lib.getExe install;
      ExecStart = lib.getExe start;
      KillSignal = "SIGINT";
      Restart = "on-failure";
      RestartSec = 30;
      LimitNOFILE = 100000;
      MemoryHigh = "14G";
      MemoryMax = "16G";
      TimeoutStartSec = "2h";
      TimeoutStopSec = 120;
    };
  };
  networking.firewall.interfaces.wg1.allowedUDPPorts = [
    7777
    7778
    27015
  ];
}
