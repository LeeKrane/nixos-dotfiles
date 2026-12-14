{
  writeShellApplication,
  claude-code,
  coreutils,
  curl,
  gnugrep,
}:
writeShellApplication {
  name = "claude";
  runtimeInputs = [
    coreutils
    curl
    gnugrep
  ];
  text = ''
    if ! curl -s -o /dev/null -m 2 http://127.0.0.1:3456/teamclaude/status; then
      echo "claude-desktop: teamclaude is not answering on 127.0.0.1:3456. Start it with systemctl --user start teamclaude." >&2
      exit 1
    fi
    curl -sk -o /dev/null -m 10 --noproxy "" --proxy http://127.0.0.1:3456 https://www.example.org/ || true
    ca="''${XDG_CONFIG_HOME:-$HOME/.config}/teamclaude-ca.pem"
    if ! grep -qs -e '-----END CERTIFICATE-----' "$ca"; then
      echo "claude-desktop: teamclaude's MITM CA $ca is missing" >&2
      exit 1
    fi
    np="localhost,.localhost,127.0.0.1,::1,$(uname -n),cmem.krane.dev"
    unset ANTHROPIC_BASE_URL
    export HTTPS_PROXY=http://127.0.0.1:3456 https_proxy=http://127.0.0.1:3456
    export NODE_EXTRA_CA_CERTS="$ca" NO_PROXY="$np" no_proxy="$np"
    exec ${claude-code}/bin/claude "$@"
  '';
}
