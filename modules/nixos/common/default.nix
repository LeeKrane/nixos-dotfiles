{ pkgs, ... }:
{
  imports = [
    ./nix-settings.nix
    ./locale.nix
    ./users.nix
    ./user.nix
    ./keyboard.nix
    ./sops.nix
    ./shells.nix
    ./claude.nix
    ./teamclaude-quota-sync.nix
    ./claude-mem-sync.nix
  ];

  programs.nix-ld.enable = true;

  environment.systemPackages = with pkgs; [
    openssl
    cargo-xwin
    wine64
    llvmPackages.clang-unwrapped
    lld
    llvm
    cmake
    ninja
    poppler-utils
    strace
  ];
}
