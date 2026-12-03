#!/usr/bin/env bash
# Run: nix shell nixpkgs#nodejs_22 --command bash scripts/tests/teamclaude-quota-sync-test.sh
set -euo pipefail

ROOT="$(dirname "$(readlink -f "$0")")/../.."
node --test "$ROOT"/scripts/teamclaude-quota-sync/*.test.mjs
