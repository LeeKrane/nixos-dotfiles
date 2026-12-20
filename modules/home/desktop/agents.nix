{ pkgs, ... }:
let
  codex = pkgs.writeShellScriptBin "codex" ''
    exec "$HOME/.claude/harness/run.sh" codex ${pkgs.codex}/bin/codex "$@"
  '';
in
{
  home.packages = [
    codex
    (
      (pkgs.chatgpt.override {
        codex = pkgs.symlinkJoin {
          name = "codex";
          paths = [ codex ];
          postBuild = "ln -s ${pkgs.codex}/bin/codex-code-mode-host $out/bin/codex-code-mode-host";
          meta.mainProgram = "codex";
        };
      }).overrideAttrs
        (old: {
          postPatch = old.postPatch + ''
            archive=usr/lib/chatgpt/resources/webview.asar
            asar extract "$archive" voice-webview
            stage=$(grep -lF '"data-testid":"realtime-voice-stage-orb"' voice-webview/webview/assets/async/*.js)
            substituteInPlace "$stage" \
              --replace-fail '"data-testid":"realtime-voice-stage-orb"' 'style:{display:"none"},"data-testid":"realtime-voice-stage-orb"' \
              --replace-fail '"data-footer-passthrough":!0,className:"h-26 shrink-0"' '"data-footer-passthrough":!0,className:"hidden"'
            node --check "$stage"
            asar pack voice-webview "$archive"
          '';
        })
    )
    (pkgs.writeShellScriptBin "agent" ''
      exec "$HOME/.claude/harness/agent.sh" "$@"
    '')
  ];

  krane.hypr.extraGeneralLua = ''
    local function hide_voice_overlay()
      for _, w in ipairs(hl.get_windows()) do
        if w.class == "chatgpt" and w.title == "ChatGPT" and w.floating
            and w.size.x == 1138 and w.size.y == 2849 and w.workspace.name ~= "special:voice-overlay" then
          hl.dispatch(hl.dsp.window.move({
            window = "address:" .. w.address, workspace = "special:voice-overlay", follow = false
          }))
        end
      end
    end
    local function check_voice_overlay(w)
      if w and w.class == "chatgpt" then
        hl.timer(hide_voice_overlay, { timeout = 1, type = "oneshot" })
      end
    end
    hl.on("window.open", check_voice_overlay)
    hl.on("window.active", check_voice_overlay)
    hl.on("window.move_to_workspace", check_voice_overlay)
    hide_voice_overlay()
  '';
}
