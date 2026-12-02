# Pending-updates bar badge Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An ii bar badge, visible only when a flake-update or dependabot PR is open or a server has an open auto-upgrade failure; click opens the PR or issue.

**Architecture:** A bash script polls the unauthenticated GitHub API and prints one JSON object; a QML singleton runs it every 15 minutes and keeps the last result on failure; a bar button plus an entry in the existing bar popout show the items. Delivered as new patch series `patches/ii/12-update-badge/` after `11-lock`.

**Tech Stack:** bash + curl + jq, QML (Quickshell).

**Spec:** `docs/superpowers/specs/2026-12-02-update-badge-design.md`

**Order:** run after the agents-panel plan, which rebases the clone's `krane` branch.

## Global Constraints

- Clone: `~/src/dots-hyprland`, ii root `~/src/dots-hyprland/dots/.config/quickshell/ii` (`<ii>`). Dotfiles repo `~/.dotfiles` on `main`; commit subjects lowercase verb, no body, no Claude attribution.
- Repo polled: `LeeKrane/nixos-dotfiles`, unauthenticated, `per_page=100` on all three calls, no `Link` pagination.
- PR filter: head repo `LeeKrane/nixos-dotfiles` and head branch exactly `ci/flake-update-servers`, `ci/flake-update-desktops`, or starting `dependabot/`; everything else ignored (`-staging` branches included).
- `lane` values: `servers`, `desktops`, `dependabot`. `gateFailing` is true only for lane PRs whose title starts with `[gate failing]`.
- Issues: label `server-upgrade`, state open, entries with a `pull_request` field dropped. Per host, over all open issues, the marker `<!-- server-upgrade host=X sha=Y status=failed|recovered -->` with the newest comment `created_at` decides: `failed` shows the host with that SHA and its issue's `html_url`; `recovered` hides it. No stage is shown.
- Script: `set -euo pipefail`, `curl -fsS --max-time 20`, each response checked with `jq -e 'type=="array"'`; any failure exits non-zero with nothing on stdout. `API_URL` (default `https://api.github.com`) and `REPO` overrides.
- Output JSON: `{"prs":[{"lane","number","url","gateFailing"}],"failing":[{"host","sha","issueUrl"}]}`.
- Poll once at startup, then every 15 minutes; any failed poll keeps the last JSON and sets `stale`; tooltip shows the last successful check time.
- Horizontal bar only; `VerticalBar.qml` is not patched. No comments in code beyond one-line directives.

## Review Focus

- Host failing in two open issues: shown once, by newest marker.
- Host with a `failed` marker in an older issue and `recovered` in a newer one: hidden.
- A PR entry inside the issues response: ignored.
- API returns an HTTP error or a non-array body: non-zero exit, empty stdout, badge stays dimmed with old data.
- Zero items: badge hidden; only dependabot PR open: icon `system_update`, never critical.

## File Structure

- Create `<ii>/scripts/dotfiles/update-status.sh`: poll and print JSON.
- Create `<ii>/services/DotfilesUpdates.qml`: singleton, 15-minute Timer, `stale`.
- Modify `<ii>/modules/ii/bar/BarContent.qml`: button in a `Revealer` next to `popoutIconsRow` inside `rightSectionRowLayout`.
- Modify `<ii>/modules/ii/bar/BarIconPopout.qml`: `updates: updatesComp` in the content `Loader` map plus the component with one row per item.
- Create `~/.dotfiles/scripts/ii-agents/test-update-status.sh`.
- Modify `~/.dotfiles/docs/II-INTEGRATION.md` (series list, ends at `11-lock`).

---

### Task 1: `update-status.sh`

**Files:**
- Create: `<ii>/scripts/dotfiles/update-status.sh` (mode 755)
- Test: `~/.dotfiles/scripts/ii-agents/test-update-status.sh`, using the curl-stub pattern of `scripts/tests/server-upgrade-report-test.sh` (curl stub answers from `$FIX/<path>.json`, `API_URL=https://api.test`, `REPO=a/b`; the stub also supports exit 22 and a non-array body)

**Interfaces:**
- Produces: the output JSON from Global Constraints. Consumed by Task 2.

- [ ] **Step 1: Write the failing test** with fixtures and checks (use the `check` helper style of `test-agents-sh.sh`):
  - Pulls: one servers lane PR, one desktops lane PR with title `[gate failing] ...`, one `dependabot/github_actions/x` PR, one foreign-repo PR, one `ci/flake-update-servers-staging` PR, one other branch. Expected `prs` has exactly three entries with lanes `servers`, `desktops`, `dependabot`; only the desktops one has `gateFailing == true`.
  - Issues: one entry with a `pull_request` key (ignored); issue 1 holds host `tarronax` `failed` (older) and issue 2 holds `tarronax` `recovered` (newer): hidden. Host `taragarmr` `failed` in issues 3 and 4: one `failing` entry with the newer SHA and issue 4's URL.
  - A `2>/dev/null` run where the curl stub exits 22, and one where the pulls body is `{}`: both exit non-zero with empty stdout.
  - Empty arrays everywhere: stdout is `{"prs":[],"failing":[]}`.
- [ ] **Step 2: Run** `bash ~/.dotfiles/scripts/ii-agents/test-update-status.sh`. Expected: FAIL, script missing.
- [ ] **Step 3: Implement** `update-status.sh` per the constraints. Build the JSON with one `jq` program per response; avoid large values on argv (temp file with `--slurpfile`, as `agents.sh`).
- [ ] **Step 4: Run** the test. Expected: all `ok`.
- [ ] **Step 5: Lint** `nix shell nixpkgs#shellcheck -c shellcheck -x -S style ~/.dotfiles/scripts/ii-agents/test-update-status.sh <ii>/scripts/dotfiles/update-status.sh`. Expected: no output.
- [ ] **Step 6: Commit** the test: `git -C ~/.dotfiles add scripts/ii-agents/test-update-status.sh && git -C ~/.dotfiles commit -m "add update badge status script tests"`.

### Task 2: Service, bar button, popout

**Files:**
- Create: `<ii>/services/DotfilesUpdates.qml`
- Modify: `<ii>/modules/ii/bar/BarContent.qml`, `<ii>/modules/ii/bar/BarIconPopout.qml`

**Interfaces:**
- Consumes: Task 1 script via `${Directories.scriptPath}/dotfiles/update-status.sh`.
- Produces: singleton `DotfilesUpdates` with `var prs`, `var failing`, `bool stale`, `date lastSuccess`, `int count` (`prs.length + failing.length`), `bool anyFailing`.

- [ ] **Step 1: Implement `DotfilesUpdates.qml`** shaped like `ClaudeAgents.qml` (Timer, Process, StdioCollector): poll at `Component.onCompleted` and every 900000 ms, skip a tick while running, on success replace data and clear `stale`, on non-zero exit set `stale` and keep data.
- [ ] **Step 2: Edit `BarContent.qml`**: inside `rightSectionRowLayout`, next to `popoutIconsRow`, add a `Revealer` (`reveal: DotfilesUpdates.count > 0`) holding a `RippleButton` with icon `system_update` (red `dns` when `anyFailing`), a count dot styled like `NotificationUnreadCount`, opacity reduced when `stale`, and a tooltip listing items ("Server update #N", "Desktop update #N (gate failing)", "Actions bump #N", "<host> failed <sha>", plus "last successful check HH:MM" when stale). Click: one item runs `Quickshell.execDetached(["xdg-open", url])`; several set `GlobalStates.barPopout = "updates"`, `barPopoutScreen` and `barPopoutAnchor` and `sidebarRightOpen = false`, as `BarPopoutIcon.onClicked` does.
- [ ] **Step 3: Edit `BarIconPopout.qml`**: add `updates: updatesComp` to the `sourceComponent` map and an `updatesComp` `Component` with a column of rows (one per PR and failing host), each opening its URL with `xdg-open` on click.
- [ ] **Step 4: Verify by eye.** Run the clone's ii (`qs -p <ii>`, assumed to work; otherwise after Task 3's switch). Expected: with PR #19 open (or any lane/dependabot PR) the badge shows with a count; click opens it; with none, the badge is hidden; with the network off (`nmcli networking off` or by pointing the script at a bad URL), the icon dims and the tooltip shows the last successful check time.

### Task 3: Series, docs, verification

**Files:**
- Create: `~/.dotfiles/patches/ii/12-update-badge/` (patch files)
- Modify: `~/.dotfiles/docs/II-INTEGRATION.md`, `~/.dotfiles/scripts/lint.sh` (only if the `scripts/ii-agents/*.sh` glob does not already cover the new test; it does today)

- [ ] **Step 1: Commit in the clone** on top of `krane/11-lock` (after the agents plan's rebase, `krane` ends there): `git -C ~/src/dots-hyprland add -A && git -C ~/src/dots-hyprland commit -m "bar: add pending updates badge"`, then `git -C ~/src/dots-hyprland tag krane/12-update-badge`.
- [ ] **Step 2: Export** with the "export every series again" block from `docs/II-INTEGRATION.md`. Expected: a new `patches/ii/12-update-badge/0001-*.patch` and no other diff.
- [ ] **Step 3: Docs.** Add `12-update-badge` to the series list and a `### 12-update-badge` section with the test command `bash scripts/ii-agents/test-update-status.sh [<ii root>]`.
- [ ] **Step 4: Verify.** `bash scripts/lint.sh` and `nix flake check` in `~/.dotfiles`; `bash scripts/ii-agents/test-update-status.sh` passes. Expected: exit 0.
- [ ] **Step 5: Commit** `git -C ~/.dotfiles add patches/ii docs/II-INTEGRATION.md && git -C ~/.dotfiles commit -m "add pending updates badge to the bar"`.
- [ ] **Step 6: Ask the user to run the switch twice** on a desktop and check the badge on the target. Do not run the switch yourself.

### Task 4: Close out (after verification, final review and the user's approval)

- [ ] **Step 1:** Delete this plan and `docs/superpowers/specs/2026-12-02-update-badge-design.md`; commit `remove update badge plan and spec`.
