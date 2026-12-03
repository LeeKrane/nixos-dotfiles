# Handoff: per-account warm-up

All 4 plan tasks are committed and verified (`just test`, `just lint`, `nix build .#teamclaude-warmup`, `just eval-host taragarmr`). Opus whole-branch review done; its Important findings (claude eating the account list via stdin, failed warm-up not re-reading status, skip list ignored after the wait) are fixed with tests that failed first.

## Left
1. Deploy to taragarmr and run the VERIFY.md row (not done; nothing was deployed).
2. Final plan step, needs the user's approval: delete `docs/superpowers/plans/2026-12-02-per-account-warmup.md`, the spec, and this file; commit `remove teamclaude warmup spec and plan`.

## Rulings and limits
- Clump test: the first-processed account yields (its stored phase is 10 s earlier than the other's chain-step time).
- Placed-but-unwarmed accounts keep `seeded: false` with `warmNotBefore` set until warmed.
- Rounded (10 min) identical-start tests stop at N=7: from N=8 the S/4 cap is under the rounding, accounts stay stuck. Spec states this.
- Unfixed minors: `poll` runs under `|| log`, so errexit is off inside it (state_update now guards its own jq failure); shellcheck SC2016 is excluded in the Nix package and disabled in the script; test suite runs about 2 min (scenarios run 8 in parallel).
- Real traffic and server-side reset rounding are unverified.
