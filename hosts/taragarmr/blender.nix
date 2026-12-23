{ inputs, pkgs, ... }:
let
  blenderPkgs = inputs.nixpkgs-blender.legacyPackages.${pkgs.stdenv.hostPlatform.system};
in
{
  environment.systemPackages = [ (blenderPkgs.blender.override { rocmSupport = true; }) ];
}
