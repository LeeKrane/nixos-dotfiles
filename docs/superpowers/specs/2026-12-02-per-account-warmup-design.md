# Per-account warm-up service

## Intent

Each Claude seat has a rolling 5-hour usage window that starts on the first request after the previous one ends. If all seats reset at the same time, they are all cold or all exhausted together. This service gives every TeamClaude account its own window start, spaced about 5h / N apart, so resets are spread across the day and some seat is always about to reset.

TeamClaude's built-in `warmup` cannot do this: it warms every idle account in one batch and has no per-account offset.

## Goals

- Warm each account once per window, at its own offset from its neighbours. The target spacing is 5h / N.
- Create the initial offsets itself.
- Keep the offsets by chaining: an account is warmed when its window has ended, so its next reset is about 5 h after the warm-up. After seeding, no fixed clock slots exist. Slots are recomputed at every chain step and never stored.
- Rebalance: when accounts are added or removed, or windows drift or clump, move accounts back toward even spacing by delaying warm-ups, never by advancing them. Deviations of 20 minutes or less are ignored. A delay is at most 1 h or S/4 per cycle, whichever is smaller, where S is the current spacing.
- Check before every warm-up that the account's window has ended, as far as TeamClaude can know (see Constraints).
- Apply the same wait rule as TeamClaude's rolling warm-up: if the reset is less than 2 minutes away, wait until reset + 10 s, then warm. If the window is running with more time left, skip and look again on the next poll.
- Warm disabled and cordoned accounts too.

## Non-goals

- No usage or quota display. TeamClaude status already has it.
- No rotation or routing changes.
- No window start earlier than the previous window's end. Rebalancing only delays.
- No use of TeamClaude's own `warmup` setting. If `.warm.enabled` is true in status, the service logs an error and warms nothing.

## Constraints

- Runs on taragarmr only, as a systemd user service next to the teamclaude service (modules/home/common/teamclaude.nix). It starts after and stops with `teamclaude.service`.
- Data source is `teamclaude status --json`. Per account it reads `name`, `type`, `provider`, `status`, `disabled`, `cordoned`, `quota.unified5hReset` (epoch ms), `quota.unified7d`, `quota.sessionWindowStated` and the entitlement cooldown field. The port is `.server.port`. The status JSON has no `accountUuid` or `orgUuid`.
- Eligible accounts: `type == "oauth"`, `provider == "anthropic"`, `quota.sessionWindowStated != false`.
- Skip an eligible account while its `status` is `error`, `exhausted` or `throttled`, while an entitlement cooldown is active, or while `quota.unified7d >= 1`. This is TeamClaude's own warmer skip list. A refused warm-up steps the entitlement cooldown from 5 to 15 to 60 minutes, so the service must not send one into it. Disabled and cordoned are the deliberate exceptions.
- Warm-up request: `claude -p --bare --model haiku --output-format text hi` with `ANTHROPIC_BASE_URL=http://127.0.0.1:<port>/tc-acct/<pin>`. The pin is the account name, URL-encoded as TeamClaude's `encodePinComponent` does. `ANTHROPIC_API_KEY` is the proxy key from `proxy.apiKey` in `~/.config/teamclaude.json`, as TeamClaude's own warmer passes it. `claude` must be the real binary on the unit's PATH, not the fish function.
- A pinned request skips the disabled test and the cordon rules, because the pin path never asks them (TeamClaude 1.1.32 source: pin handling goes through `capBars`). It also skips status, utilization and the entitlement cooldown, so those are checked by the service. Operator budget caps (`maxUsage`, `maxSpend`) still outrank a pin. A refused or failed warm-up is logged.
- `quota.unified5hReset` is learned only from response headers on traffic through the proxy, or from the usage probe, which is off on taragarmr. A window started elsewhere (claude.ai, another machine) shows as null. TeamClaude also clears an expired reset to null on every status read. Null therefore means unknown or ended. The service treats it as probably idle and accepts an occasional wasted warm-up. Because a reset reads null the moment it passes, the service stores each account's last known reset itself.
- Account names are rewritten in place when an email gains a second org. State is keyed by name, so a renamed account looks like a new one. The service logs when a known name disappears.
- Tools: bash and jq, built as a Nix writeShellApplication. Tests follow the existing scripts/tests/*-test.sh style, with a fake `teamclaude` and a fake `claude`.

## Approaches

A. One polling loop (chosen). One process wakes every 60 s, reads status, decides per account. State is small, and a changed account count needs no regeneration.

B. One systemd timer per account with fixed offsets. Rejected: the timer list must be regenerated when accounts change, fixed times drift from the real window chain, and the reset check is still needed.

C. TeamClaude's `warmup rolling` after seeding by hand. Rejected: it cannot seed, and it keeps one shared anchor rather than per-account offsets.

Rebalancing alternatives considered: jump straight to the ideal slot (an account can be cold for almost 5 h), and rebalance only when the account count changes (drift and clumps stay). Chosen: gradual delay, capped per cycle.

## Design

Poll every 60 s. If `teamclaude status --json` fails (server down), skip the poll. Read status once per poll. If `.warm.enabled` is true, log an error and stop there. Process accounts one at a time, in name order.

### State

File `~/.local/state/teamclaude-warmup/state.json`, written atomically (temp file then rename). Per account name:
- `seeded`: true once the account has been warmed by this service or adopted.
- `lastReset`: the last known 5-hour reset (epoch ms), taken from the status re-read after a warm-up, or from any future reset seen later.
- `warmNotBefore`: epoch ms. Set by seeding or by a rebalancing delay. Cleared when the account is warmed or a future reset appears.
- `holdUntil`: epoch ms.
- `lastAttemptAt`: epoch ms.

### Phase

All phases are compared on one 5 h circle: a phase is an epoch time modulo 5 h. An account's phase is:
- its `unified5hReset`, if that is in the future;
- else its `warmNotBefore`, if set;
- else `lastReset`, if seeded;
- else none.

The phase set is the accounts that are eligible, not on the skip list, and have a phase. N is the size of the phase set, plus the account being placed or stepping if it is not already in it. An eligible account with no phase counts toward N only once it has one.

### Per-account decision

For each eligible account that is not on the skip list:

1. Window running. If `unified5hReset` is in the future: if it is more than 2 minutes away, the account is adopted if it was not seeded, `warmNotBefore` is cleared, and nothing else happens. If it is 2 minutes or less away and the account is seeded, sleep in the loop until reset + 10 s, re-read status, and continue with the account as if its window had ended.
2. Hold. If `holdUntil` is in the future, skip.
3. Pending warm-up. If `warmNotBefore` is set: skip until it is reached. When reached, re-run step 1 on a fresh read, then warm without recomputing anything.
4. Seeding. If the account is not seeded, it has no window and nothing is pending, place it (see Seeding).
5. Chain step. Otherwise the account is seeded, idle and due. Rebalance (see Rebalancing); the result is either a warm-up now or a `warmNotBefore`.

Warm-up. Send the request, set `lastAttemptAt`, mark `seeded`, clear `warmNotBefore`, then re-read status. If it shows a future reset R, store `lastReset = R` and `holdUntil = R - 2 min`. If it shows no future reset, `holdUntil = lastAttemptAt + 5 h`, a warning is logged, and `lastReset` keeps its old value (other accounts then see a stale phase for it). The hold ends 2 minutes before the reset so the 2-minute wait can fire.

### Seeding

Adoption: an eligible account with a future reset that is not in state is marked seeded at that window. This also covers a lost state file. The service never moves a window that exists.

Placement of unseeded accounts that have no window and nothing pending, in name order:
- If the phase set is empty, the first is placed at now, and the M accounts being placed are spaced 5h / M apart from now.
- Otherwise each is placed at the midpoint of the largest gap between phases on the circle, and counted in the phase set before the next is placed.

When several gaps are equally large, the one that starts at the lowest phase wins. The placement is stored as `warmNotBefore`, the next time at or after now that has the chosen phase. It is computed once and not recomputed.

### Rebalancing

Rebalancing runs at a chain step for the stepping account only. Each account runs it at its own chain step, so the others move at theirs.

1. Take the phase set. The stepping account's phase is the chain-step time (now) modulo 5 h, not its `lastReset`. Using `lastReset` compares the stepping account's old window with the new window of an account that stepped a moment earlier, so accounts that start on one phase would never separate.
2. Sort by phase, from phase 0 with no wrap-around. Put each phase that is 10 minutes or less after the previous one in the same cluster (clusters chain, so a cluster can be wider than 10 minutes), and order each cluster by name. This gives the cyclic order.
3. Let S = 5 h / N. For each account as anchor, assign slots anchor phase + k * S to the accounts in cyclic order starting from the anchor. An account's delay is the forward distance from its phase to its slot, modulo 5 h. Compute the total and the maximum.
4. Choose the anchor with the smallest total delay. Equal totals are broken by the smaller maximum delay, then by the lowest anchor name. Totals are compared exactly. The cluster ordering in step 2 is what keeps two accounts that are a few minutes apart from each blaming the other.
5. Let d be the stepping account's delay under that choice. If d is 20 minutes or less, or at least 5 h minus 20 minutes (it is just past its slot), warm now. Otherwise set `warmNotBefore = now + min(d, 1 h, S / 4)`, where now is the chain-step time.
6. N = 1: warm now.

Effects:
- A shifted account is cold for up to min(1 h, S / 4) beyond its natural reset per cycle. Real requests still start its window. A window that real traffic starts while an account waits clears its `warmNotBefore`, and its phase follows the new window.
- Removing an account widens its neighbours' spacing, then recomputed slots pull the accounts to 5 h / (N - 1). Adding an account places it into the largest gap by seeding, then the others move to 5 h / (N + 1).
- State loss: accounts with a future reset are adopted. Accounts with no window are placed again by seeding and can stay cold for up to 5 h. Rebalancing does not cover that path.
- Each chain step adds the 10 s buffer, warm-up latency and up to one poll, so a window drifts by up to about 1 minute per cycle. If the server rounds resets up to 10 minutes, the drift per cycle is up to 10 minutes. Drift below the tolerance is not corrected. Beyond it, rebalancing corrects it.
- There is no separate drift check and no stricter correction mode. Two such mechanisms were tried in the simulation (a global deviation trigger with an exact assignment, and a rule delaying an account that sits too close behind its predecessor). Both made things worse: they chased each other and left more stuck states. The stuck states came from the tie rule, which the exact comparison and the narrower cluster fixed.
- Not verified: whether TeamClaude's own routing prefers an account that has no running window. If it does, real traffic often starts a delayed account's window early, which slows convergence.

### Verification already done (hand simulation, throwaway code, not in the repo)

A discrete simulation of the algorithm above, with a 60 s poll, 5 s warm-up latency and 10 s buffer, over 50 to 60 cycles:
- Scratch seeding of 1, 2, 3, 5 accounts gives exact spacing. Adding a 4th to 3, removing one of 4, remove-then-add, clumped starts of 4 and 6 accounts, and state loss all settle with every gap within 20 minutes of S, and no account is warmed before its reset.
- Random runs on seeds the design was not tuned on (400 per noise model, 1 to 7 accounts, 15% of them starting on one identical phase, up to 3 adds or removes, 60 cycles): worst final gap off S was 20 minutes with no drift, 20 with 1 minute of drift and 10-minute rounding, 21 with 3 minutes of drift, 32 with 10 minutes of random drift per window. No run broke the bound of 20 minutes plus rounding plus drift. With no drift no run was still delaying in its last 10 cycles; with drift, corrections continue within the noise. No warm-up was ever sent before the previous reset.
- Identical starts: 2 to 8 accounts on one phase separate to within 20 minutes without rounding, and 2 to 7 with 10-minute rounding. Pairs exactly at, just over and under the 10-minute cluster boundary, in both name orders, settle to within 20 minutes.
- Earlier versions failed on this: using the stepping account's `lastReset` as its phase left identical starts stuck (14 of 300 runs) and a pair just over the cluster width stuck; a cluster width of 20 minutes with totals within 20 minutes counted equal left gaps 40 to 90 minutes off in about 1 of 100 runs. A stricter correction mode and a predecessor-gap rule were also tried and were worse.
- Open limit: a delay is at most S / 4. With resets rounded to 10 minutes, S / 4 is under 10 minutes from 8 accounts on, so delayed accounts land on the same mark again and stay stuck (the service test with 8 identical starts and rounding ends 250 minutes off). The service targets up to 8 accounts without rounding and up to 7 with it; the tests cover exactly that.
- Tolerance 10 minutes with a 1 h cap did not settle: with 5 or more accounts the 1 h step skipped over a whole slot and accounts chased each other. That is why the step is capped at S / 4 and the tolerance is 20 minutes.

The service's tests must reproduce these scenarios with a fake clock, run at least 60 cycles (convergence takes up to about 35), and assert: final gaps within 20 minutes of S plus rounding, no warm-up before the previous reset, and no delay longer than min(1 h, S / 4). A run that makes no delays proves nothing, so the gap check is the one that catches a stuck state.

## My calls (not discussed)

- 60 s poll interval.
- Name order for ties and for placing several unseeded accounts.
- Same model (haiku) and prompt (hi) as TeamClaude's warmer.
- Tolerance 20 minutes, cluster width 10 minutes and cap min(1 h, S / 4), chosen from the simulation above.
- A seeded account's window that real traffic started keeps that phase until rebalancing moves it.
- Log to the journal only. One line for each warm-up, wait, delay, refusal, adoption, placement, missing account, skip-list change and error. A poll with no change logs nothing.

## Left to the builder

- Script and module file names and where they live.
- The exact status field names for the entitlement cooldown and weekly utilization (check `teamclaude status --json`).
- Test fixtures and the fake clock.
- Whether the 5 h hold after a failed warm-up should end earlier when status gives a rate-limit end time.
