{ pkgs, ... }:
let
  codex = pkgs.writeShellScriptBin "codex" ''
    exec "$HOME/.claude/harness/run.sh" codex ${pkgs.codex}/bin/codex "$@"
  '';
in
{
  home.packages = [
    codex
    (pkgs.chatgpt.override {
      codex = pkgs.symlinkJoin {
        name = "codex";
        paths = [ codex ];
        postBuild = "ln -s ${pkgs.codex}/bin/codex-code-mode-host $out/bin/codex-code-mode-host";
        meta.mainProgram = "codex";
      };
    })
    (pkgs.writeShellScriptBin "agent" ''
      exec "$HOME/.claude/harness/agent.sh" "$@"
    '')
  ];
}
