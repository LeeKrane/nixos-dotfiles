{ pkgs, ... }:
{
  # install.sh's setup UI and `just check` need these without `nix develop`.
  environment.systemPackages = with pkgs; [
    just
    gum
    pv
  ];

  # The soymou module already inits starship.
  programs.starship.enable = false;

  # HM home.sessionVariables only reaches bash/zsh; fish is NixOS-managed, so it exports
  # SSH_AUTH_SOCK itself for the gcr ssh-agent.
  programs.fish.interactiveShellInit = ''
    set -gx SSH_AUTH_SOCK $XDG_RUNTIME_DIR/gcr/ssh
  '';

  # Without a GUI (ssh session) the gcr passphrase popup is unreachable; this loads the key
  # into a private agent for this shell and asks in the terminal.
  environment.etc."fish/functions/sshu.fish".text = ''
    function __sshu_cleanup --on-event fish_exit
        set -q SSHU_AGENT_PID; and kill $SSHU_AGENT_PID
    end

    function sshu --description 'ssh-add with the passphrase prompt in this terminal'
        if not set -q SSHU_AGENT_PID
            ssh-agent -c | source
            set -g SSHU_AGENT_PID $SSH_AGENT_PID
        end
        env SSH_ASKPASS_REQUIRE=never ssh-add $argv
    end
  '';
}
