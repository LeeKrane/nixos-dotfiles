#!/usr/bin/env bash
# Usage: update-claude-desktop.sh [VERSION]; bumps version and hash in pkgs/claude-desktop/package.nix, newest by default.
set -euo pipefail

PACKAGES_URL="${PACKAGES_URL:-https://downloads.claude.ai/claude-desktop/apt/stable/dists/stable/main/binary-amd64/Packages}"
PKG="${PKG:-$(dirname "$(dirname "$(readlink -f "$0")")")/pkgs/claude-desktop/package.nix}"

rows="$(curl -fsSL "$PACKAGES_URL" | awk 'BEGIN { RS = ""; FS = "\n" }
    {
        delete f
        for (i = 1; i <= NF; i++) { k = $i; sub(/: .*/, "", k); v = $i; sub(/^[^:]*: /, "", v); f[k] = v }
        if (f["Package"] == "claude-desktop" && f["Architecture"] == "amd64") print f["Version"], f["Filename"], f["SHA256"]
    }')"
[ -n "$rows" ] || { echo "no amd64 claude-desktop in $PACKAGES_URL" >&2; exit 1; }

VERSION="${1:-$(cut -d' ' -f1 <<<"$rows" | sort -V | tail -n1)}"
row="$(awk -v v="$VERSION" '$1 == v' <<<"$rows")"
[ "$(grep -c . <<<"$row")" -eq 1 ] || { echo "claude-desktop $VERSION: expected one index entry" >&2; exit 1; }
read -r _ filename sha <<<"$row"
[ "$filename" = "pool/main/c/claude-desktop/claude-desktop_${VERSION}_amd64.deb" ] || { echo "unexpected Filename $filename" >&2; exit 1; }
[[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "bad SHA256 $sha" >&2; exit 1; }

[ "$(grep -c '^  version = "' "$PKG")" -eq 1 ] && [ "$(grep -c 'hash = "sha256-' "$PKG")" -eq 1 ] \
    || { echo "$PKG: expected one version and one hash line" >&2; exit 1; }
OLD="$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$PKG")"
if [ "$VERSION" = "$OLD" ]; then
    echo "claude-desktop already at $OLD"
    exit 0
fi

sri="sha256-$(python3 -c 'import base64,sys;print(base64.b64encode(bytes.fromhex(sys.argv[1])).decode())' "$sha")"
tmp="$(mktemp "$PKG.XXXXXX")"
sed -e "s|^  version = \".*\";$|  version = \"$VERSION\";|" -e "s|hash = \"sha256-[^\"]*\";|hash = \"$sri\";|" "$PKG" >"$tmp"
mv "$tmp" "$PKG"

echo "claude-desktop $OLD -> $VERSION"
