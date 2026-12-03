# Handoff: check teamclaude-warmup on taragarmr

Date: 2026-12-03. The service was deployed and its VERIFY.md row passed. This file lists what to check a few days later to see whether it works over time. Real traffic and the server's reset rounding were not checked at deploy time.

## Checks (on taragarmr)

1. `systemctl --user status teamclaude-warmup` is `active (running)` and has not restarted. Check `NRestarts`.
2. `journalctl --user -u teamclaude-warmup --since "3 days ago" | rg -i "error|failed|unreadable|vanished"` prints nothing, or only lines you can explain.
3. `journalctl --user -u teamclaude-warmup --since "3 days ago" | rg "placed|adopted|delaying|has a window"` shows each seat warmed about once per 5 h, not more.
4. `teamclaude status --json | jq -r '.accounts[] | [.name, (.quota.unified5hReset // 0 | ./1000 | todate)] | @tsv'` shows reset times spread about 5 h / N apart. N is the number of seats.
5. `jq . ~/.local/state/teamclaude-warmup/state.json` has every seat with `seeded: true` and no `warmNotBefore` far in the past.
6. `teamclaude status --json | jq .warm.enabled` is `false`. If it is `true`, the service logs an error and warms nothing.

## Not working if

- Any seat has not been warmed for more than 5 h while it is not disabled, exhausted or throttled.
- All seats reset within 20 minutes of each other after 2 days. Rebalancing is not converging.
- Warm-ups are refused: log lines with `failed (claude exit`.
