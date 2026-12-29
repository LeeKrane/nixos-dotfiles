{ pkgs, ... }:
{
  imports = [ ];

  # Claude Code plus what its hooks call (`rtk hook claude`, `codegraph prompt-hook`; node and bun
  # for plugin hooks).
  home.packages = [
    pkgs.claude-code
    pkgs.rtk
    pkgs.codegraph
    pkgs.nodejs_22 # also provides npx (skills CLI)
    pkgs.bun
  ];
}
