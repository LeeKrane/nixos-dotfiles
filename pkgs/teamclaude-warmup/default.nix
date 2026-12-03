{
  lib,
  writeShellApplication,
  teamclaude,
  claude-code,
  jq,
  coreutils,
  gnused,
}:
writeShellApplication {
  name = "teamclaude-warmup";
  runtimeInputs = [
    teamclaude
    claude-code
    jq
    coreutils
    gnused
  ];

  # Drops the shebang; writeShellApplication adds its own.
  text = lib.concatStringsSep "\n" (
    lib.tail (lib.splitString "\n" (builtins.readFile ../../scripts/teamclaude-warmup.sh))
  );

  excludeShellChecks = [ "SC2016" ];

  meta.mainProgram = "teamclaude-warmup";
}
