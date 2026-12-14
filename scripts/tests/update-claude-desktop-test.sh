#!/usr/bin/env bash
# Run: bash scripts/tests/update-claude-desktop-test.sh
set -euo pipefail

SCRIPT="$(dirname "$(readlink -f "$0")")/../update-claude-desktop.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
failures=0
check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

hex_old=8b615bee7356063648abccaf8e8213bfd0bea095f57fb25415d0ab207a333ae3
hex_new=0000000000000000000000000000000000000000000000000000000000000001
stanza() { printf 'Package: %s\nVersion: %s\nArchitecture: %s\nFilename: %s\nSHA256: %s\n\n' "$@"; }
{
    stanza claude-desktop 19.9903.1 amd64 pool/main/c/claude-desktop/claude-desktop_19.9903.1_amd64.deb "$hex_old"
    stanza claude-desktop 19.10000.2 amd64 pool/main/c/claude-desktop/claude-desktop_19.10000.2_amd64.deb "$hex_new"
    stanza claude-desktop 20.1.0 arm64 pool/main/c/claude-desktop/claude-desktop_20.1.0_arm64.deb "$hex_new"
    stanza claude-desktop 19.9.0 amd64 pool/other/claude-desktop_19.9.0_amd64.deb "$hex_new"
} >"$WORK/Packages"
reset_pkg() {
    printf '%s\n' '    {' '      hash = "sha256-i2Fb7nNWBjZIq8yvjoITv9C+oJX1f7JUFdCrIHozOuM=";' '    }' '  version = "19.9903.1";' >"$WORK/package.nix"
}
run() { PACKAGES_URL="file://$WORK/Packages" PKG="$WORK/package.nix" bash "$SCRIPT" "$@" 2>&1; }

reset_pkg
out="$(run)"
check 'newest amd64 by version order' grep -qx 'claude-desktop 19.9903.1 -> 19.10000.2' <<<"$out"
check 'version bumped' grep -qx '  version = "19.10000.2";' "$WORK/package.nix"
check 'hash as SRI' grep -qx '      hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE=";' "$WORK/package.nix"

out="$(run 19.9903.1)"
check 'explicit version' grep -qx 'claude-desktop 19.10000.2 -> 19.9903.1' <<<"$out"
check 'hex to SRI round trip' grep -qx '      hash = "sha256-i2Fb7nNWBjZIq8yvjoITv9C+oJX1f7JUFdCrIHozOuM=";' "$WORK/package.nix"
check 'already current' grep -qx 'claude-desktop already at 19.9903.1' <<<"$(run 19.9903.1)"

reset_pkg
check 'unknown version fails' eval '! run 1.2.3 >/dev/null'
check 'unexpected Filename fails' eval '! run 19.9.0 >/dev/null'
check 'arm64 ignored' eval '! run 20.1.0 >/dev/null'
check 'failures leave the file untouched' grep -qx '  version = "19.9903.1";' "$WORK/package.nix"

echo '  version = "1";' >>"$WORK/package.nix"
check 'two version lines fail' eval '! run >/dev/null'

[ "$failures" -eq 0 ] || { echo "$failures failed" >&2; exit 1; }
