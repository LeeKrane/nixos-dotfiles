# Overlays for every host's pkgs, exposed as `overlays.default`.
[
  (import ./ii-fixes.nix)
  (import ./ani-cli.nix)
  (import ./dolphin-darkly-selection.nix)
  (import ./gsr-ui-fractional-scale.nix)
  (import ./hadolint-deps.nix)
  (final: _prev: import ../pkgs { pkgs = final; })
]
