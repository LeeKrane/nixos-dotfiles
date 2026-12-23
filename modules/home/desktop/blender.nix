{ inputs, pkgs, ... }:
let
  blenderPkgs = import inputs.nixpkgs-blender {
    inherit (pkgs.stdenv.hostPlatform) system;
    config = {
      allowUnfree = true;
      cudaSupport = true;
    };
  };
in
{
  home.packages = [ blenderPkgs.blender ];
}
