# Pending-updates bar badge: design

## Intent

The update cycle (weekly flake-update PRs, monthly dependabot bump, nightly server auto-upgrades) is only visible as one-shot notifications. A bar badge shows what is still waiting, so nothing is missed after a notification is dismissed.

## Goals

- One badge in ii's bar, visible only when something is pending: an open flake-update or dependabot PR, or a server with an open auto-upgrade failure.
- Click opens the PR or issue. With several items, a popout lists them.
- Survives home-manager switches and ii updates.

## Non-goals

- Success or per-server health reporting. Healthy servers need no attention.
- Changing the existing `flake-update-notify` and `server-upgrade-notify` units.
- A full server list, settings toggle, or GitHub login.

## Anti-goals

- A badge that clears itself on a failed poll (offline, rate limit): stale data stays, dimmed.
- Showing unrelated PRs.

## Constraints

- ii wipes `~/.config/quickshell` on every switch (`docs/II-INTEGRATION.md`), so the code lives in a patch series applied to the pinned dots-hyprland (`21733c3`), new `patches/ii/12-update-badge/`, after `11-lock`.
- Repo `LeeKrane/nixos-dotfiles` is public; the GitHub API is called unauthenticated (`x-ratelimit-limit: 60` per IP per hour, verified). Desktops behind one NAT share the limit. Budget per desktop: 4 polls/h x (2 + number of open `server-upgrade` issues) calls.
- `curl` and `jq` are on the ii session PATH.

## Approaches

1. **ii polls GitHub itself (chosen).** A script plus a QML service in the patch series, 15-minute Timer, no shared state.
2. Systemd user timer writes a status file, ii reads it. Rejected: a second scheduler and failure mode, and nothing else consumes the file.
3. Extend `flake-update-notify` to publish state. Rejected: it is a daily oneshot blocked on `notify-send --wait`, and its state only dedupes notifications.

## Design

**Filter.** An open PR counts if its head repo is `LeeKrane/nixos-dotfiles` and its head branch is exactly `ci/flake-update-servers`, `ci/flake-update-desktops`, or starts with `dependabot/`. The `-staging` branches never open PRs and are not matched. All other PRs are ignored. Dependabot only bumps GitHub Actions monthly (`.github/dependabot.yml`, one grouped PR). A lane PR whose title starts with `[gate failing]` is critical, as `flake-update-notify.sh` matches it. Dependabot PRs never go critical.

**`lane` values.** `servers` (tooltip "Server update #N"), `desktops` ("Desktop update #N"), `dependabot` ("Actions bump #N").

**Data.**
- `GET /repos/LeeKrane/nixos-dotfiles/pulls?state=open&per_page=100`, filtered as above.
- `GET .../issues?labels=server-upgrade&state=open&per_page=100`, keeping only entries without a `pull_request` field (the endpoint also returns PRs), then `GET .../issues/N/comments?per_page=100` for each open issue.
- Failure state is decided per host across all open issues, not per issue: take every marker `<!-- server-upgrade host=X sha=Y status=failed|recovered -->` of that host, newest by comment `created_at`. If it is `failed`, the host is failing with that SHA and that issue's URL. A `recovered` latest marker hides the host. Marker parsing follows `latest_markers` in `scripts/server-upgrade-report.sh`.
- The marker has no stage, so the stage is not shown. Only host and SHA appear.
- Limit of 100 per call is accepted; no `Link` pagination.

**Script.** `scripts/dotfiles/update-status.sh` lives in the ii tree (added by the patch, run through `${Directories.scriptPath}/dotfiles/update-status.sh`, like `claude/agents.sh`). It prints one JSON object `{prs: [{lane, number, url, gateFailing}], failing: [{host, sha, issueUrl}]}`. It runs with `set -euo pipefail`, uses `curl -fsS --max-time 20`, and checks each response with `jq -e 'type=="array"'`. Any failure exits non-zero with no JSON on stdout. An `API_URL` environment override points it at fixtures, as `server-upgrade-report.sh` does.

**Service.** `services/DotfilesUpdates.qml`, a singleton shaped like `ClaudeAgents.qml` (Timer, Process, StdioCollector). It polls once at startup, then every 15 minutes. Any failed poll keeps the last JSON and sets `stale = true`; the next success clears it. It records the time of the last success.

**Bar.** `modules/ii/bar/BarContent.qml`: a `RippleButton` in a `Revealer` in `rightSectionRowLayout`, next to `popoutIconsRow`, visible only when the item count is above zero. Only the horizontal bar is in scope; `VerticalBar.qml` is not patched.
- Not inside `rightSidebarButton` (a click there toggles the sidebar).
- Not a `BarPopoutIcon` (hidden when `bar.iconPopouts=false`).
- Popout, used when several items are pending: `Bar.qml` already creates `BarIconPopout` on every bar. It is driven by `GlobalStates.barPopout` (a string), `barPopoutScreen` and `barPopoutAnchor`, which the badge button sets on click, together with `sidebarRightOpen = false`, as `BarPopoutIcon.onClicked` does. `BarIconPopout.qml` gets an `updates: updatesComp` entry in its content `Loader` map. Its `cardHeight` is fixed at 600, so the card is taller than a few rows need; accepted.

**UI.** Icon `system_update` for PRs, red `dns` when a server is failing. A count dot is drawn like `NotificationUnreadCount`. Tooltip lines: "Server update #N", "Desktop update #N (gate failing)", "Actions bump #N", "<host> failed <sha>". One item: click runs `xdg-open <url>`. Several: popout rows, each opens its URL. Stale data: dimmed icon, tooltip adds "last successful check HH:MM".

## Failure modes

- Rate limit (403/429) or offline: stale, badge stays.
- Issue comments without a marker are ignored.
- A host that fails before it queues a report, or is offline, never appears. Accepted.
- API JSON shape change: script exits non-zero, data goes stale.

## Documentation

Add `12-update-badge` to the patch series list in `docs/II-INTEGRATION.md` (the list ends at `11-lock`).

## Verification

- Script test `scripts/ii-agents/test-update-status.sh` (precedent: `test-agents-sh.sh`), using the `API_URL` override and fixtures: lane PR, dependabot PR, foreign-branch PR (ignored), `-staging` branch PR (ignored), gate-failing PR, issue list containing a PR entry (ignored), a host with a failed marker in an older issue and a recovered marker in a newer one (hidden), a host failing in two open issues (shown once), a non-array response (non-zero exit), HTTP error (non-zero exit). The test is added to the shellcheck globs in `lint.sh` and, like the agents test, is not added to `check.yml`.
- `nix flake check`, two switches on tarmantria (the second proves the patches reapply). Check by eye with whatever PR is open at the time, and against fixtures if none: badge shows, click opens the PR, badge hides when no items remain, stale dimming when offline.

## Left to the builder

Exact QML structure and the popout's visual details.
