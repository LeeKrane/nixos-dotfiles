{
  lib,
  writeShellApplication,
  jq,
  gawk,
  coreutils,
  util-linux,
  iproute2,
  systemd,
}:
writeShellApplication {
  name = "homelab-ctl";
  runtimeInputs = [
    jq
    gawk
    coreutils
    util-linux
    iproute2
    systemd
  ];

  # Drops the shebang; writeShellApplication adds its own.
  text = lib.concatStringsSep "\n" (
    lib.tail (lib.splitString "\n" (builtins.readFile ../../scripts/homelab-ctl.sh))
  );

  meta.mainProgram = "homelab-ctl";
}
