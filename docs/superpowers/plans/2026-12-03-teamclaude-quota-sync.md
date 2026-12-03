# TeamClaude Quota Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every desktop and taragarmr share the newest quota reading of every teamclaude account, injected into each local proxy.

**Architecture:** One dependency-free Node tool, `teamclaude-quota-sync`, with an `agent` mode (user unit on each participating host) and a `hub` mode (system unit on taragarmr, wg0 only). The agent reads local `/teamclaude/status` every 6 s, POSTs new readings to the hub, and injects the merged reply through a new teamclaude control route added by a Nix patch.

**Tech Stack:** Node 22 (`node:http`, `node:test`), Nix (`stdenvNoCC`, `makeBinaryWrapper`), sops-nix, home-manager user units.

**Spec:** `docs/superpowers/specs/2026-12-03-teamclaude-quota-sync-design.md`

## Global Constraints

- No npm dependencies; run with `nodejs_22`, the Node teamclaude already ships.
- All HTTP through `node:http`, never `fetch` (teamclaude refuses control POSTs with `Origin` or cross-site `sec-fetch-site`).
- Buckets synced: `unified5h`, `unified7d`, `unified7dSonnet`, `unified7dFable`. Not `scopedWeekly`.
- Accounts match by `name` only. No identity guard.
- Merge: per `(account, bucket)` newest `seenAt` wins, ties keep the stored one. `host` is for logs only.
- Hub rejects a reading with `seenAt` more than 60 000 ms ahead of its clock.
- Local read and hub sync every 6000 ms.
- Hub binds `(import lib/wireguard.nix).wg0.hub.ip` (192.168.82.1), port 37880, firewall open on `wg0` only, starts after `wg-quick-wg0.service`.
- Every hub request needs `Authorization: Bearer <token>`, compared in constant time (sha256 digests + `timingSafeEqual`, as in `hosts/taragarmr/claude-mem.nix`).
- Secret: sops section `teamclaude-sync`, key `teamclaude-sync/token`. A host without the section gets no unit.
- Participants: taragarmr, tariognatha, tarmantria, taractias.
- Repo rules: no code comments except the allowed kinds (CLAUDE.md); commit subjects only, lowercase verb first; commit on `main`.

## Review Focus

1. Hub unreachable or wg0 down: agent keeps running, keeps reading locally, re-sends unsent readings on the next successful sync. Test: `agent tick survives hub failure and resends` (Task 3).
2. teamclaude restarting or not answering: agent tick is skipped without crashing. Test: `agent tick survives proxy failure` (Task 3).
3. A host's own reading coming back in the merged reply: not injected (equal `seenAt`). Test: `toInject skips equal seenAt` (Task 1).
4. A merged reading whose `reset` has already passed: not injected. Test: `toInject skips past reset` (Task 1).
5. Wrong token, garbage JSON or an oversized body at the hub: 401 / 400 / 413 and state unchanged. Test: `hub rejects bad requests` (Task 2).

---

### Task 1: Pure sync logic

**Files:**
- Create: `scripts/teamclaude-quota-sync/lib.mjs`
- Test: `scripts/teamclaude-quota-sync/lib.test.mjs`
- Create: `scripts/tests/teamclaude-quota-sync-test.sh` (runs `node --test scripts/teamclaude-quota-sync/`; header line `# Run: nix shell nixpkgs#nodejs_22 --command bash scripts/tests/teamclaude-quota-sync-test.sh`)
- Modify: `justfile` `test` recipe: add `nixpkgs#nodejs_22` to the `nix shell` list
- Modify: `.github/workflows/check.yml`: add a step `teamclaude-quota-sync tests` running `nix shell --inputs-from . nixpkgs#nodejs_22 -c bash scripts/tests/teamclaude-quota-sync-test.sh`

**Interfaces:**
- Produces:
  - `type Reading = {account: string, bucket: Bucket, value: number, reset: number|null, seenAt: number, host: string}`
  - `BUCKETS: readonly ['unified5h','unified7d','unified7dSonnet','unified7dFable']`
  - `readingsFromStatus(status: object, host: string): Reading[]`: one per account and bucket where `quota[bucket]` and `quota[bucket+'SeenAt']` are non-null; `reset` from `quota[bucket+'Reset']` (null if absent).
  - `mergeReadings(state: State, readings: Reading[], now: number): {state: State, accepted: Reading[]}`: `State = {[account]: {[bucket]: Reading}}`; pure (returns a new state); rejects unknown bucket, non-finite `value`/`seenAt`, `seenAt > now + 60000`.
  - `stateReadings(state: State): Reading[]`
  - `newSince(local: Reading[], sent: Map<string, number>): Reading[]`: key `JSON.stringify([account, bucket])`; new when `seenAt` > the `sent` value or the key is absent.
  - `toInject(merged: Reading[], local: Reading[], knownAccounts: Set<string>, now: number): {inject: Map<string, Record<Bucket, {value, reset, seenAt}>>, unknown: string[]}`

- [ ] **Step 1: Write failing tests** in `lib.test.mjs` (`node:test`, `node:assert/strict`):
  - `readingsFromStatus` on `{accounts:[{name:'priv', quota:{unified5h:0.4, unified5hReset:2000, unified5hSeenAt:1000, unified7d:null, unified7dSeenAt:null}}]}` with host `'h1'` returns `[{account:'priv', bucket:'unified5h', value:0.4, reset:2000, seenAt:1000, host:'h1'}]`.
  - `mergeReadings keeps newest`: stored seenAt 1000, incoming 900 not accepted; incoming 1100 accepted and stored.
  - `mergeReadings tie keeps stored`: equal seenAt, different value: stored value unchanged, `accepted` empty.
  - `mergeReadings rejects future`: now 0, seenAt 60001 rejected; 60000 accepted.
  - `mergeReadings rejects bad input`: bucket `'scopedWeekly'`, value `NaN`, seenAt `'x'` all rejected, no throw.
  - `newSince`: sent has `priv/unified5h = 1000`; local seenAt 1000 gives none; 1001 gives one.
  - `toInject skips equal seenAt`: merged and local identical gives empty `inject`.
  - `toInject skips past reset`: merged seenAt newer, reset 500, now 1000 gives empty.
  - `toInject injects newer`: merged `priv/unified7d` seenAt 2000 reset 9999, local seenAt 1000, now 1500: `inject.get('priv').unified7d` equals `{value, reset:9999, seenAt:2000}`; reset `null` also injects.
  - `toInject reports unknown account`: merged account `'ghost'` not in `knownAccounts`: `unknown` is `['ghost']`, nothing in `inject`.

- [ ] **Step 2: Run** `nix shell nixpkgs#nodejs_22 -c node --test scripts/teamclaude-quota-sync/`. Expected: FAIL, module not found.
- [ ] **Step 3: Implement** the exports above in `lib.mjs`.
- [ ] **Step 4: Run** the same command. Expected: all pass. Then `bash scripts/tests/teamclaude-quota-sync-test.sh` inside that shell passes.
- [ ] **Step 5: Commit** `add teamclaude quota sync merge logic`.

### Task 2: HTTP client and hub

**Files:**
- Create: `scripts/teamclaude-quota-sync/http.mjs`, `scripts/teamclaude-quota-sync/hub.mjs`
- Test: `scripts/teamclaude-quota-sync/hub.test.mjs`

**Interfaces:**
- Consumes: `mergeReadings`, `stateReadings` (Task 1).
- Produces:
  - `request(url: string, {method?: string, headers?: object, body?: object, timeoutMs?: number}): Promise<{status: number, json: any}>`: `node:http` only, JSON body, default timeout 5000 ms, sends no `Origin`/`sec-fetch-*`; rejects on network error or timeout; `json` is `null` for an empty or non-JSON body.
  - `startHub({host: string, port: number, token: string, stateFile: string, now?: () => number}): Promise<{port: number, close(): Promise<void>}>` (`port` 0 picks a free one).
  - Route `POST /sync`, body `{readings: Reading[]}`, reply 200 `{readings: Reading[]}` (full merged state after merging). Missing or wrong bearer: 401; body over 65536 bytes: 413; bad JSON or `readings` not an array: 400; any other path or method: 404.
  - State: loaded from `stateFile` at start (missing or unreadable: empty, logged); after accepted changes, written to `stateFile + '.tmp'` and renamed.

- [ ] **Step 1: Write failing tests** in `hub.test.mjs`, starting the hub on `127.0.0.1`, port 0, temp `stateFile`, using `request`:
  - `hub merges and returns full state`: host A posts one reading, host B posts `[]`; B's reply contains A's reading.
  - `hub rejects bad requests`: no token 401; wrong token 401; `'not json'` 400; `{readings: 5}` 400; 70 000-byte body 413; `GET /sync` 404. A following valid empty sync returns the earlier readings unchanged.
  - `hub persists across restart`: post, close, start again on the same `stateFile`; an empty sync returns the reading.
  - `hub survives corrupt state file`: file contains `'{'`; hub starts and returns `[]`.
- [ ] **Step 2: Run** `node --test scripts/teamclaude-quota-sync/` in the nodejs shell. Expected: hub tests FAIL.
- [ ] **Step 3: Implement** `http.mjs` and `hub.mjs`.
- [ ] **Step 4: Run** again. Expected: all pass.
- [ ] **Step 5: Commit** `add teamclaude quota sync hub`.

### Task 3: Agent and CLI

**Files:**
- Create: `scripts/teamclaude-quota-sync/agent.mjs`, `scripts/teamclaude-quota-sync/main.mjs`
- Test: `scripts/teamclaude-quota-sync/agent.test.mjs`

**Interfaces:**
- Consumes: `readingsFromStatus`, `newSince`, `toInject` (Task 1); `request`, `startHub` (Task 2).
- Produces:
  - `createAgent({proxyUrl: string, hubUrl: string, token: string, host: string, now?: () => number, log?: (msg: string) => void}): {tick(): Promise<void>}`. One tick: GET `proxyUrl + '/teamclaude/status'` (failure: log, return); `newSince`; POST `hubUrl + '/sync'` with bearer (failure or non-200: log, return, nothing marked sent); mark posted readings sent; `toInject` against the reply; for each account POST `proxyUrl + '/teamclaude/quota/inject'` with body `{account, buckets}` (failure: log, continue); log each unknown account name once per process.
  - `main.mjs`: `teamclaude-quota-sync agent|hub`. Env: agent `TQS_PROXY_URL` (default `http://127.0.0.1:3456`), `TQS_HUB_URL`, `TQS_TOKEN_FILE`, `TQS_HOST`; hub `TQS_LISTEN_HOST`, `TQS_LISTEN_PORT`, `TQS_TOKEN_FILE`, `TQS_STATE_FILE`. Token read once, trimmed; empty: exit 1. Agent runs `tick()` every 6000 ms, never two at once.

- [ ] **Step 1: Write failing tests** in `agent.test.mjs` with a fake proxy (`node:http` server answering `/teamclaude/status` from a mutable object and recording inject bodies) and a real hub from Task 2:
  - `two agents converge`: proxy A has `priv/unified5h` seenAt 1000, proxy B has none; tick A, tick B; B's proxy received inject `{account:'priv', buckets:{unified5h:{value, reset, seenAt:1000}}}`; tick A again; A's proxy received no inject.
  - `agent tick survives hub failure and resends`: hub URL points to a closed port; tick does not throw; then start the hub at that URL and tick; hub state holds the reading.
  - `agent tick survives proxy failure`: proxy closed; tick does not throw and makes no hub request.
  - `agent skips unknown account once`: hub holds `ghost`; two ticks; one log line naming `ghost`, no inject.
- [ ] **Step 2: Run** the suite. Expected: agent tests FAIL.
- [ ] **Step 3: Implement** `agent.mjs` and `main.mjs`.
- [ ] **Step 4: Run** the suite. Expected: all pass.
- [ ] **Step 5: Commit** `add teamclaude quota sync agent`.

### Task 4: teamclaude inject route

**Files:**
- Create: `pkgs/teamclaude/quota-inject.patch` (adds `src/quota-inject.js`; inserts the route in `src/server.js` just before `// Status endpoint`, about line 1031 in 1.1.32)
- Create: `pkgs/teamclaude/quota-inject.test.mjs`
- Modify: `pkgs/teamclaude/package.nix`: `patches = [ ./quota-inject.patch ];`, `doCheck = true;`, `nativeCheckInputs = [ nodejs_22 ];`, `checkPhase` runs `node --test` on the test with `QUOTA_SYNC_HTTP` set to `${../../scripts/teamclaude-quota-sync/http.mjs}` and `TEAMCLAUDE_SRC` set to the patched `src`.

**Interfaces:**
- Consumes: `request` (Task 2) via `process.env.QUOTA_SYNC_HTTP`.
- Produces: `POST /teamclaude/quota/inject`, body `{account: string, buckets: {[bucket]: {value: number, reset: number|null, seenAt: number}}}`, reply 200 `{applied: string[], skipped: string[]}`; unknown account: 404 `{error}`; bad body: 400. In `quota-inject.js`: `injectQuota(accounts: object[], body: object): {applied, skipped}`, assigning `quota[b]`, `quota[b+'Reset']`, `quota[b+'SeenAt']` only when `seenAt` is newer than the local `SeenAt` (null counts as older), for the four buckets only; no other call.

- [ ] **Step 1: Write the failing test** `quota-inject.test.mjs`: start `node $TEAMCLAUDE_SRC/index.js server --headless` with a temp `HOME`, `TEAMCLAUDE_CONFIG` pointing at a config with one long-lived account `priv` (dummy token) and a free `proxy.port`; wait for `/teamclaude/status`.
  - `inject applies newer reading`: inject `unified7d {value:0.5, reset: now+86400000, seenAt: now-1000}`; reply `applied: ['unified7d']`; status shows `quota.unified7d === 0.5` and `unified7dSeenAt === now-1000`.
  - `inject ignores older reading`: inject seenAt `now-5000` with value 0.9; `skipped: ['unified7d']`, value stays 0.5.
  - `inject unknown account`: `'ghost'` gives 404.
  The sandbox has no network. If the server needs config to start without upstream requests (prober, warmer), set it in the test config.
- [ ] **Step 2: Build with the check but without the patch**: `nix build .#teamclaude`. Expected: check FAILS with 404 on inject.
- [ ] **Step 3: Write** `src/quota-inject.js` and the route; generate the patch with `diff -ru` against the unpacked 1.1.32 tarball.
- [ ] **Step 4: Build** again. Expected: success, all three tests pass in the build log.
- [ ] **Step 5: Commit** `add quota inject route to teamclaude`.

### Task 5: Package, units, secrets and docs

**Files:**
- Create: `pkgs/teamclaude-quota-sync/default.nix`: `stdenvNoCC` copying `scripts/teamclaude-quota-sync/*.mjs` except tests to `$out/lib`, `makeBinaryWrapper ${lib.getExe nodejs_22} $out/bin/teamclaude-quota-sync --add-flags $out/lib/main.mjs`; `doCheck` runs `node --test` on the test files from the source dir.
- Modify: `pkgs/default.nix`: add `teamclaude-quota-sync`.
- Create: `modules/nixos/common/teamclaude-quota-sync.nix`: when `hasSection "teamclaude-sync"` (or specialArg `forceTeamclaudeSync`): `sops.secrets."teamclaude-sync/token"` owner `config.krane.user.name`, mode `0400`; `home-manager.users.${user}.systemd.user.services.teamclaude-quota-sync` with `After`/`PartOf`/`BindsTo` `teamclaude.service` (as `hosts/taragarmr/teamclaude-warmup.nix`), `Restart = "always"`, `RestartSec = 5`, env `TQS_HUB_URL=http://192.168.82.1:37880` (IP from `lib/wireguard.nix`), `TQS_TOKEN_FILE` the secret path, `TQS_HOST=${hostName}`. Import it where that directory's modules are listed.
- Create: `hosts/taragarmr/teamclaude-quota-sync-hub.nix`, imported in `hosts/taragarmr/default.nix`: same gate; `systemd.services.teamclaude-quota-sync-hub` with `DynamicUser`, `StateDirectory = "teamclaude-quota-sync"`, `LoadCredential = "token:<secret path>"`, env `TQS_TOKEN_FILE=%d/token`, `TQS_STATE_FILE=/var/lib/teamclaude-quota-sync/state.json`, `TQS_LISTEN_HOST` the wg0 hub IP, `TQS_LISTEN_PORT=37880`, `after`/`wants` `wg-quick-wg0.service`, `StartLimitIntervalSec = 0`, `RestartSec = 5`; `networking.firewall.interfaces.wg0.allowedTCPPorts = [ 37880 ]`.
- Modify: `flake.nix`: add `checks.teamclaude-sync-eval` mirroring `checks.claude-mem-eval` (about lines 680-712), evaluating taragarmr with `forceTeamclaudeSync = true`, failing unless the hub binds the wg0 IP, port 37880 opens only on `wg0`, and the agent user unit exists.
- Modify: `secrets/README.md`: `teamclaude-sync/token` row in the keys table (taragarmr and the three desktops, `krane:0400`), plus a short section: `openssl rand -hex 32`, same value in every participating host's file.
- Modify: the core doc that owns teamclaude today: one paragraph on what the sync does and where it lives.

- [ ] **Step 1: Write the failing check**: add `checks.teamclaude-sync-eval` first; `nix build .#checks.x86_64-linux.teamclaude-sync-eval` FAILS (module missing).
- [ ] **Step 2: Implement** the package, both modules and the imports.
- [ ] **Step 3: Verify**: `nix build .#checks.x86_64-linux.teamclaude-sync-eval .#teamclaude-quota-sync .#teamclaude` succeed; `just eval taragarmr` and `just eval tariognatha` succeed (sections absent, so no units); `scripts/lint.sh` passes.
- [ ] **Step 4: Update** `secrets/README.md` and the core doc.
- [ ] **Step 5: Commit** `add teamclaude quota sync service`.

### Task 6: Rollout (user, after review)

Not for a subagent. The user runs these; the implementer lists them in the handoff.

- [ ] Generate a token (`openssl rand -hex 32`) and add `teamclaude-sync: {token: ...}` to `secrets/taragarmr.yaml` (from a desktop) and to each desktop's own file on that desktop; commit.
- [ ] Deploy taragarmr, then each desktop.
- [ ] Verify: `journalctl --user -u teamclaude-quota-sync -f` shows syncs and no errors; using an account on one desktop changes `teamclaude status --json | jq '.accounts[] | {name, s: .quota.unified5hSeenAt}'` on another within about 12 s; `curl -m 3 http://<taragarmr public IP>:37880/sync` from outside wg0 fails to connect.
