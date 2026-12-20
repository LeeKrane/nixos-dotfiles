{ pkgs, ... }:
{
  home.packages = [
    (pkgs.writeShellScriptBin "codex" ''
      exec "$HOME/.claude/harness/run.sh" codex ${pkgs.codex}/bin/codex "$@"
    '')
    (pkgs.writeShellScriptBin "agent" ''
      exec "$HOME/.claude/harness/agent.sh" "$@"
    '')
  ];
}
