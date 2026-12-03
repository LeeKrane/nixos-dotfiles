# TeamClaude quota sync

## Intent

Every desktop and taragarmr run their own teamclaude proxy over the same Claude accounts. A proxy learns an account's quota only from responses to its own requests: all seats are long-lived tokens, which get `403` on `/api/oauth/usage`. So each host sees a stale, partial picture, and the agents tab (ii patch `patches/ii/04-agents/0005-agents-add-teamclaude-accounts-section.patch`) shows it. Goal: every participating host always knows the newest reading of every account's quota windows, both in the agents tab and in its proxy's routing.

## Goals

- Each quota reading taken on any participating host reaches every other participating host within seconds.
- The local teamclaude applies those readings, so its status output and its account switching use fleet-wide quota.
- Each host keeps working on its own when the hub or wg0 is down: local proxy, local readings, last merged state.

## Non-goals

- No change to how Claude Code reaches the proxy; each host keeps its local teamclaude.
- No token or credential sync. Only quota numbers and timestamps travel.
- No agents-tab change beyond what injection already gives. The tab keeps rendering `teamclaude status`.
- Forecast accuracy: unused, ignore its behaviour under injection.
- Hosts other than taragarmr and the desktops (`tariognatha`, `tarmantria`, `taractias`).

## Anti-goals

- The hub or any sync port reachable from outside wg0.
- A relayed reading that looks fresher than it is, or that loops back to the hub as a new reading.
- One account's quota applied to a different account.

## Constraints

- Long-lived accounts have `accountUuid`, `orgUuid` and profile all `null`. The only cross-host key is the account **name**; all hosts use the same names for the same accounts.
- teamclaude is the npm tarball in `pkgs/teamclaude/package.nix` (1.1.32 now). It has no change event, webhook or stream for quota.
- teamclaude control routes (`/teamclaude/*`) are refused to inference-scope keys. The proxy binds `127.0.0.1:3456`, so loopback clients pass the proxy-key gate.
- `GET /teamclaude/status` lists accounts by `name` with `quota.<bucket>`, `<bucket>Reset` and `<bucket>SeenAt` for `unified5h`, `unified7d`, `unified7dSonnet`, `unified7dFable` (checked on 1.1.32). `SeenAt` is the receiving host's clock (`Date.now()`).
- Secrets: per-host sops files, per-section gating (`secrets/README.md`). A desktop's file can be edited only on that desktop.
- Precedent for a wg0-only service with a shared token: `hosts/taragarmr/claude-mem.nix` (hub at `192.168.82.1`, `lib/wireguard.nix`).

## Approaches considered

- **One central teamclaude on taragarmr, clients route through it.** No code, one true quota state, one token refresher. Rejected: every host loses Claude when taragarmr or wg0 is down.
- **Clients only read taragarmr's status.** Trivial. Rejected: shows only what taragarmr saw.
- **Sync hub with injection (chosen).** Each host keeps its proxy; a small hub merges readings and pushes them to every host, which injects them into its local proxy. Costs a custom tool and a small teamclaude patch.

## Design

### Components

One Node tool, no dependencies, run with the Node teamclaude already ships. Two modes:

- `agent`: a systemd user unit on each participating host (taragarmr included), `After`/`PartOf` `teamclaude.service` like `hosts/taragarmr/teamclaude-warmup.nix`.
- `hub`: a systemd unit on taragarmr only.

### Data

A reading is `{account, bucket, value, reset, seenAt, host}`. `seenAt` is the time the source proxy saw it (its `<bucket>SeenAt`), never a relay time. `host` is the host that first observed it.

Merge rule everywhere: per `(account, bucket)`, the reading with the newest `seenAt` wins; ties keep the stored one. Cross-host comparison relies on NTP; the hub rejects a reading with `seenAt` more than 60 s ahead of its own clock, so a skewed host can't pin a value.

In scope: the four buckets above. `scopedWeekly` (per-family weekly buckets) is out of scope for now.

Only readings with a value travel. A window clearing at its reset is not a reading: each proxy clears it locally from the reset time it already holds.

### Agent

1. Every 6 s, read `GET http://127.0.0.1:3456/teamclaude/status`.
2. For each account and bucket with a value, a reading is *local and new* when its `seenAt` is newer than both the last value sent and the last value injected for that `(account, bucket)`. POST only those to the hub. An idle host sends nothing.
3. Hold one SSE stream to the hub, `GET /stream?since=<version>`. For each pushed reading whose `host` is not this host, whose `reset` is still in the future and whose `seenAt` is newer than local, call the inject endpoint on the local proxy and record it as injected. An account the local proxy doesn't know is logged once per name, then skipped.
4. On hub loss: keep polling and injecting nothing; buffer nothing beyond the latest reading per `(account, bucket)`; on reconnect, POST what is newer than the hub has (the hub's snapshot on reconnect tells) and resume the stream with `since`.

### Hub

- Binds `192.168.82.1` only (from `lib/wireguard.nix`); the port opens on `wg0` only in the NixOS firewall. Every request needs `Authorization: Bearer <token>`; compare in constant time.
- `POST /readings`: merge; bump a monotonic version per accepted change.
- `GET /stream?since=<v>`: SSE. First the readings changed since `v` (all of them when `v` is missing or older than the hub's history), then each accepted change as it happens; keepalive comment every 25 s.
- State persists to a JSON file in its state directory, written after changes; loaded at start.

### Account identity guard

A name that exists on only some hosts just doesn't sync there; nothing breaks. The danger is one name meaning two different accounts on two hosts: wrong quota would steer routing. Guard (my call): the weekly reset time is the same for one account on every host. The hub rejects a reading whose `unified7dReset` differs by more than 2 min from the stored, still-future `unified7dReset` of that account, and logs the account and both hosts. A weekly rollover passes, since the stored reset is then in the past.

### teamclaude patch

- New file `src/quota-inject.js`; about 2 lines in `server.js` add `POST /teamclaude/quota/inject` to the control-route chain, so it inherits the control-plane gate.
- Body: `{account: <name>, buckets: {<bucket>: {value, reset, seenAt}}}`. For each bucket, assign value, reset and `<bucket>SeenAt = seenAt` only when `seenAt` is newer than the local `SeenAt`. Unknown account or bucket: skip, report in the reply.
- Assign the fields only; call no follow-up (no outside-spend observation, no burn-rate or forecast, no session-reset switch). Routing reads `account.quota` directly, so the next request already sees the injected values, and teamclaude's own expiry handling clears them at their reset like any other reading.
- Applied in `pkgs/teamclaude/package.nix` via `patches`. `checkPhase` runs a Node test that starts the patched module, injects a reading and checks `/teamclaude/status` shows it with the source `seenAt`, and that an older reading is ignored. Written so it could go upstream; submitting it is a separate decision.

### Secrets and config

- New sops section `teamclaude-sync` with one key, `token` (`openssl rand -hex 32`), in `secrets/taragarmr.yaml` and each desktop's file. Per-section gating: a host without the section gets no agent or hub unit.
- The user adds the section on each desktop by hand; taragarmr's file is edited from a desktop.
- Hub port: builder's pick, next to 37878.

## Left to the builder

- Module layout (a home module for the agent, a NixOS module on taragarmr for the hub), file names, port.
- Tests for agent and hub logic (merge, loop prevention, identity guard, reconnect) in the style of `scripts/tests/`.
- Docs: the secret in `secrets/README.md`, the feature in the matching core doc.
