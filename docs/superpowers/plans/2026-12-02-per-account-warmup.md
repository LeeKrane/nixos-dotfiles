# Per-account warm-up service Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A bash+jq user service on taragarmr that warms each TeamClaude account's 5-hour window at its own offset and rebalances the offsets.

**Architecture:** One script, `scripts/teamclaude-warmup.sh`, polls `teamclaude status --json` every 60 s, keeps small JSON state, and warms accounts through `claude -p` pinned by `/tc-acct/<name>`. Two pure subcommands (`rebalance`, `place`) hold the spacing algorithms so they are testable alone. It is packaged like `pkgs/flake-update-notify` and run from a taragarmr-only home-manager unit.

**Tech Stack:** bash, jq, Nix `writeShellApplication`, systemd user service, tests in `scripts/tests/*-test.sh` style.

**Spec:** `docs/superpowers/specs/2026-12-02-per-account-warmup-design.md`. Read it first; it owns the algorithm and the TeamClaude behaviour claims.

## Global Constraints

- Poll every 60 s. Wait rule: reset <= 2 min away means sleep until reset + 10 s, re-read status, continue. Reset > 2 min away means skip.
- Constants in ms: period 5 h = 18000000, tolerance 20 min = 1200000, cluster width 10 min = 600000, step cap 1 h = 3600000, also capped at S/4 where S = period / N. Up to 8 accounts are supported and tested, up to 7 when the server rounds resets to 10 minutes.
- Warm-up command: `claude -p --bare --model haiku --output-format text hi` with `ANTHROPIC_BASE_URL=http://127.0.0.1:<.server.port>/tc-acct/<URL-encoded account name>` and `ANTHROPIC_API_KEY=<proxy.apiKey from ~/.config/teamclaude.json>`.
- Eligible: `type == "oauth"`, `provider == "anthropic"`, `quota.sessionWindowStated != false`. Skip list: `status` in `error`, `exhausted`, `throttled`; `entitlementDeniedUntil` in the future; `quota.unified7d >= 1`. `disabled` and `cordoned` are not skipped.
- State: `$XDG_STATE_HOME/teamclaude-warmup/state.json` (default `~/.local/state`), written by temp file then rename, shape `{"accounts":{"<name>":{"seeded":bool,"lastReset":ms|null,"warmNotBefore":ms|null,"holdUntil":ms|null,"lastAttemptAt":ms|null}}}`.
- If `.warm.enabled` is true in status, log an error and warm nothing. Server down or unparseable status: skip the poll, change nothing.
- Journal logging only, one line per warm-up, wait, delay, refusal, adoption, placement, vanished account, skip-list change and error. A poll with no change logs nothing.
- Code carries no comments except the shebang and one-line env-var header (like `scripts/flake-update-notify.sh`). Commit messages: subject line only, lowercase verb, no attribution. Write files only with Write/Edit.

## Review Focus

- Status call fails or returns invalid JSON: the poll is skipped, state is untouched. Pinned in Task 2.
- A warm-up fails (claude exits non-zero or missing): hold 5 h from the attempt, no retry every poll. Pinned in Task 2.
- Account named `vergil@krane-solutions.com` or with spaces or `/`: the pin is URL-encoded exactly. Pinned in Task 2.
- State file missing or corrupt: accounts with a future reset are adopted, the rest are re-seeded, no crash. Pinned in Task 3.
- An account disappears or is renamed between polls: logged once, its state entry is dropped, and a renamed account is treated as new. Pinned in Task 3.

---

### Task 1: Spacing algorithms as subcommands

**Files:**
- Create: `scripts/teamclaude-warmup.sh`
- Create: `scripts/tests/teamclaude-warmup-test.sh`

**Interfaces:**
- Produces: `teamclaude-warmup rebalance` reads `{"others":[{"name":string,"ts":ms}],"me":{"name":string,"ts":ms}}` on stdin and prints `{"n":int,"delayMs":int,"waitMs":int}`. `ts` is any timestamp whose value modulo 5 h is the account's phase; for `me` it is the chain-step time (now), for the others their reset, `warmNotBefore` or `lastReset`. `n` = others + 1. `waitMs` = 0 when `delayMs` <= tolerance or >= period - tolerance, else min(`delayMs`, 1 h, period / n / 4).
- Produces: `teamclaude-warmup place` reads `{"nowMs":ms,"phases":[ms],"unseeded":[string]}` and prints `{"<name>":warmNotBeforeMs}` for every unseeded name, in name order.
- Produces: with no argument the script runs the poll loop (Tasks 2 and 3); an unknown argument exits 2.

Rebalance and placement follow the spec sections Rebalancing and Seeding exactly: phases sorted from 0 with no wrap, each phase within 10 min of the previous joining its cluster (chained), clusters ordered by name; anchor chosen by smallest total delay compared exactly, then smaller maximum delay, then lowest anchor name; placement at the midpoint of the largest gap, or evenly spaced from now when there are no phases.

- [ ] **Step 1: Write the failing tests** in `scripts/tests/teamclaude-warmup-test.sh`, in the `check`/`run` style of `scripts/tests/flake-update-notify-test.sh`. Minutes below are timestamps in minutes, converted to ms in the test. Expected `waitMs` in minutes:
  - `n=1`: me a@0, no others: 0.
  - even three: me a0@0, others a1@100, a2@200: 0.
  - clump, me yields: me b@0, other a@0: delayMs 150, waitMs 37.5.
  - clump, me first: me a@0, other b@0: 0.
  - near pair, me yields: me a0@6, other a1@0: delayMs 144, waitMs 37.5. Me first: me a1@0, other a0@6: 0.
  - pair 20 min apart: me b@20, other a@0: delayMs 130, waitMs 37.5.
  - just over the cluster width: me b@0, other a@10.001: 0. Me a@10.001, other b@0: waitMs 37.5.
  - wrap: me a@299, other b@1: 0. Me b@1, other a@299: delayMs 148, waitMs 37.5.
  - four, me yields: me b@0, others a@10, c@150, d@225: delayMs 85, waitMs 18.75.
  - four, me first: me a@10, others b@0, c@150, d@225: 0.
  - one ahead: me d@0, others a@0, b@100, c@200: delayMs 75, waitMs 18.75.
  - place, empty phases: nowMs 0, unseeded [c, a, b]: a at 0, b at 100, c at 200 minutes.
  - place, midpoint: nowMs 10 min, phases 0/100/200 min, unseeded [x]: 50 min.
  - place, next cycle: nowMs 60 min, same phases: 350 min.
  - unknown subcommand: exit 2.
- [ ] **Step 2: Run the tests; expect FAIL** (script missing). Run: `nix shell nixpkgs#curl nixpkgs#jq nixpkgs#gawk --command bash scripts/tests/teamclaude-warmup-test.sh`.
- [ ] **Step 3: Implement the `rebalance` and `place` subcommands** in `scripts/teamclaude-warmup.sh` (bash dispatch plus a jq program for each). Integer ms arithmetic in jq is exact at these magnitudes.
- [ ] **Step 4: Run the tests; expect all pass.**
- [ ] **Step 5: Commit** `add teamclaude warmup spacing algorithms`.

### Task 2: Poll core, warm-up request and hold

**Files:**
- Modify: `scripts/teamclaude-warmup.sh`
- Modify: `scripts/tests/teamclaude-warmup-test.sh`

**Interfaces:**
- Consumes: Task 1's subcommands are not used here.
- Produces: env hooks for tests: `WARMUP_ONCE=1` (one poll then exit), `WARMUP_CLOCK_FILE` (file holding the current time in ms, read instead of the system clock; the test's `sleep` stub adds the slept seconds to it), `WARMUP_STATE_DIR`, `TEAMCLAUDE_CONFIG` (path to the teamclaude config holding `proxy.apiKey`), `WARMUP_POLL_SECONDS` (default 60).
- Produces: functions `now_ms`, `read_status` (fails on invalid JSON), `eligible` and `skip_reason` (jq filters over one status account), `pin_for <name>` (URL-encoded pin), `warm <name>` (spawns claude, then re-reads status and writes `lastReset`, `holdUntil`, `lastAttemptAt`, `seeded`).

Test fixtures: a fake `teamclaude` stub printing `$LOG_DIR/status.json` for `status --json`; a fake `claude` stub that records its args and `ANTHROPIC_BASE_URL`/`ANTHROPIC_API_KEY`, and, like the real server, sets the pinned account's `quota.unified5hReset` to now + 5 h in `status.json`. Build the status fixture from the real shape: `teamclaude status --json | jq '.accounts[0], .warm.enabled, .server.port'` (sanitize names).

- [ ] **Step 1: Write the failing tests:**
  - Seeded account with no window: warm-up runs once with args `-p --bare --model haiku --output-format text hi`, base URL `http://127.0.0.1:3456/tc-acct/<name>`, key from config; afterwards state has `lastReset = now + 5h`, `holdUntil = lastReset - 2 min`, `lastAttemptAt = now`.
  - Pin encoding: account `vergil@krane-solutions.com` gives `vergil%40krane-solutions.com`; an account `a b/c` gives `a%20b%2Fc`.
  - Skip list: each of status `error`, `exhausted`, `throttled`, `entitlementDeniedUntil` in the future, `unified7d` 1: no claude call. `disabled: true` and `cordoned: true`: warmed.
  - Not eligible (type `api`, provider `codex`, `sessionWindowStated` false): no claude call.
  - Window running more than 2 min away: no call. Reset 90 s away: the `sleep` stub is called with about 100 s, then the account is warmed.
  - Hold: state `holdUntil` in the future: no call.
  - Failed warm-up (claude stub exits 1): state `holdUntil = lastAttemptAt + 5h`, and a poll one minute later makes no call.
  - `.warm.enabled` true: error logged, no claude call.
  - Status stub exits 1, and prints `not json`: no claude call, state file unchanged.
- [ ] **Step 2: Run the tests; expect FAIL.**
- [ ] **Step 3: Implement the poll loop and the functions above.** Process accounts in name order. In this task a seeded account with no window, not on hold and no `warmNotBefore` is warmed at once; Task 3 replaces that with rebalancing.
- [ ] **Step 4: Run the tests; expect all pass.**
- [ ] **Step 5: Commit** `add teamclaude warmup poll loop`.

### Task 3: Seeding, adoption, rebalancing in the loop

**Files:**
- Modify: `scripts/teamclaude-warmup.sh`
- Modify: `scripts/tests/teamclaude-warmup-test.sh`

**Interfaces:**
- Consumes: Task 1's `rebalance` and `place` (called as subcommands of the same script), Task 2's `warm`, `now_ms`, state helpers.
- Produces: the phase set as defined in the spec (future reset, else `warmNotBefore`, else `lastReset` if seeded; skip-listed accounts excluded; the stepping account's own phase is the chain-step time, not its `lastReset`), adoption, `warmNotBefore` gating with re-check, vanished-account handling, equal largest gaps resolved to the lowest phase, `lastReset` left unchanged when a warm-up shows no reset.

- [ ] **Step 1: Write the failing tests:**
  - Adoption: account with a future reset and no state entry: state shows `seeded: true`, `lastReset` = that reset, no claude call.
  - Seeding from scratch: three accounts `a0 a1 a2`, no resets, no state: over a simulated 6 hours the warm-ups happen at 0, 100 and 200 minutes (within one poll), in that name order.
  - Seeding into a gap: a0, a1, a2 evenly spaced with future resets, new account `n`: its `warmNotBefore` is the midpoint of the largest gap and it is warmed then, not before.
  - `warmNotBefore` gating: a pending account with an expired reset is not warmed before its time; if a window starts before then (status shows a future reset more than 2 min away), `warmNotBefore` is cleared and no warm-up is sent.
  - Rebalancing at a chain step: two accounts `a` and `b` whose last resets are the same phase: `a` is warmed at its reset + 10 s; `b` gets `warmNotBefore = now + 37.5 min`, and is warmed then without a second recomputation.
  - Scenario runs with a fake clock and the claude stub updating status, each at least 60 cycles; the final check in each is that every gap is within 20 min of S (plus 10 min when the stub rounds resets up to 10-minute marks), and that no warm-up was sent before the account's previous reset. (1) 3 accounts seeded from scratch: all gaps 100 min. (2) Add a 4th at cycle 12. (3) Remove one of 4 at cycle 12. (4) Remove one of 4, then add one at cycle 24. (5) Clumped start of 4 and of 6 accounts (resets 50 s apart). (6) Identical start: N = 2 to 8 accounts on one phase (resets 5 s apart) without rounding, N = 2 to 7 with 10-minute rounding. (7) A pair 10.001 min apart plus a third account 150 min away, in both name orders. A run that makes no delays does not pass on that alone; the gap check decides.
  - Vanished account: state entry dropped and one log line naming it; the same name returning is seeded as new.
  - State file missing, and state file containing `not json`: no crash; accounts with a future reset adopted, others placed.
- [ ] **Step 2: Run the tests; expect FAIL.**
- [ ] **Step 3: Implement the per-account decision from the spec's Design section** (steps 1 to 5, Seeding, Rebalancing), replacing Task 2's immediate chain-step warm-up with a call to `rebalance`; `n` for placement and rebalancing counts the phase set plus the account being placed or stepping.
- [ ] **Step 4: Run the tests; expect all pass.**
- [ ] **Step 5: Commit** `add teamclaude warmup seeding and rebalancing`.

### Task 4: Package, service on taragarmr, docs, final checks

**Files:**
- Create: `pkgs/teamclaude-warmup/default.nix`
- Modify: `pkgs/default.nix`
- Create: `hosts/taragarmr/teamclaude-warmup.nix`
- Modify: `hosts/taragarmr/default.nix` (imports)
- Modify: `docs/VERIFY.md` (one row after the teamclaude row, line 48)

**Interfaces:**
- Consumes: the finished script. Produces: package `teamclaude-warmup` with `meta.mainProgram`, and user unit `teamclaude-warmup.service` on taragarmr only.

- [ ] **Step 1: Package it** like `pkgs/flake-update-notify/default.nix` (`writeShellApplication`, shebang dropped, script read from `../../scripts/teamclaude-warmup.sh`). Its PATH must hold the real `teamclaude`, `claude` (from `pkgs.claude-code`), `jq`, `coreutils`, `gnused`. Pass `teamclaude` and `claude-code` in the way `pkgs.teamclaude` already reaches modules; check the overlay before writing it.
- [ ] **Step 2: Add the service** in `hosts/taragarmr/teamclaude-warmup.nix` as a `home-manager.users.${config.krane.user.name}` block (same pattern as `hosts/taragarmr/services.nix`): `After`, `PartOf` and `BindsTo` `teamclaude.service`, `Restart=always`, `RestartSec=5`, `WantedBy=default.target`, `ExecStart` the packaged binary. Import it from `hosts/taragarmr/default.nix`.
- [ ] **Step 3: Add the VERIFY.md row**, same columns as the teamclaude row: check `systemctl --user status teamclaude-warmup; journalctl --user -u teamclaude-warmup -n 20`, host taragarmr.
- [ ] **Step 4: Verify.** Run `just test` (all pass, including the new test file), `just lint`, and the taragarmr evaluation as `just check` does it. Expected: no failures, and the taragarmr system builds or evaluates.
- [ ] **Step 5: Commit** `add teamclaude warmup service on taragarmr`.
- [ ] **Step 6: Final review** with the full branch diff (`/code-review`), fix findings, then ask the user to approve deleting this plan and its spec. After approval, delete both files and commit `remove teamclaude warmup spec and plan`.
