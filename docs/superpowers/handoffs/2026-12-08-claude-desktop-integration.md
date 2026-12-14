# Handoff: integrate Claude Desktop (Linux beta) with teamclaude, Code Mode and claude-mem

Researched 2026-12-08 on tariognatha (NixOS, Hyprland). Route B shipped and verified 2026-12-14; Route A remains untested research. Claims marked **verified** come from official docs or local inspection; **untested** means nobody ran it.

## Constraints (verified)

- **Code Mode with auto mode works in the Desktop Code tab on 19.9903.1 with claude-code 2.1.346** (Route B); see "Code Mode in Desktop" below.
- **Signed in with a claude.ai account, Desktop forces `ANTHROPIC_BASE_URL` to Anthropic's host.** Values from the shell, saved environments and settings files are all ignored (code.claude.com/docs/en/desktop). Our session variable `ANTHROPIC_BASE_URL=http://localhost:3456` does nothing there.
- **Chat and Cowork in standard (claude.ai) mode always bypass teamclaude.** teamclaude's MITM intercepts only `api.anthropic.com` (`src/mitm.js` `hostMode`, `src/provider.js` `interceptHostsFor`). claude.ai traffic is tunnelled untouched.
- **Official package:** `.deb` only, for Debian and Ubuntu. Not in nixpkgs. There is an open PR, NixOS/nixpkgs#587988 ("init at 18.19841.1", uses nixpkgs claude-code). The community flake `github:nmcbride/claude-desktop-nix` repackages the official `.deb`, auto-bumps daily, and ships a NixOS module (`programs.claude-desktop.enable`, `cowork.kvmUsers`, OVMF/virtiofsd FHS symlinks, `vhost_vsock`).
- **The Code tab runs its own Claude Code binary**, downloaded by Desktop, unless packaged like #587988. It can differ from our pinned `pkgs/claude-code`. `/status` in a session shows the version. `programs.nix-ld.enable = true` is already set (`modules/nixos/common/default.nix:15`), so a downloaded glibc binary should run.
- **Local Code sessions read the same `~/.claude` config as the CLI**: settings.json, CLAUDE.md, skills, plugins, `~/.claude.json` MCP (code.claude.com/docs/en/desktop). Plugin hooks run from Desktop 1.32352.0 on. No doc states whether user hooks in settings.json, `statusLine` or output styles work; test them.
- **The GUI session `PATH`** (`systemctl --user show-environment`) includes `/etc/profiles/per-user/krane/bin`, so hooks find rtk, jq, teamclaude, bun and uv. gnome-keyring provides `org.freedesktop.secrets`. The xdg portal exposes `GlobalShortcuts` (Quick Entry under Wayland).

## Route A (preferred if it passes auth): Desktop in 3P gateway mode pointed at teamclaude

**Blocker to test first.** teamclaude 1.1.32 swaps the bearer but does not add the `anthropic-beta: oauth-2025-04-20` header on proxied requests. It only sends that header on its own usage calls (`src/oauth.js:140`, `src/claude-resets.js:74`). Our CLI works because the OAuth-logged-in CLI sends that header itself. A Desktop engine in gateway mode thinks it has a gateway key, so it probably won't send it, and Anthropic will likely reject the seat token.
- Mitigation to try: `inferenceCustomHeaders: {"anthropic-beta":"oauth-2025-04-20"}`.
- Untested: whether the custom header replaces or merges with the engine's own `anthropic-beta` list. If it replaces it, other betas break.
- If this fails, Route A needs a teamclaude change (inject the OAuth beta for OAuth accounts). Until then, Route B is the only route known to fit teamclaude's auth.

In gateway mode, "Chat, Cowork, and Code sessions run on Claude Code, which sends their requests to your gateway" (claude.com/docs/third-party/claude-desktop/gateway). All three tabs then go through teamclaude, so seat pooling, rotation, quota-sync to the taragarmr hub and warmup all see the traffic. Cowork is not confirmed. It runs in a QEMU VM, where `127.0.0.1` is the VM itself, and the docs say SSH sessions can't use a localhost gateway. If Cowork reaches the host through a relay that adds forwarding headers, `loopbackExempt` fails and `proxy.apiKey` returns 401. Tradeoff: no claude.ai login. Chats, projects, memory and connectors stay local, not synced with claude.ai. Remote Control and cloud environments go away.

teamclaude side (verified in 1.1.32 source):
- Loopback clients skip the proxy key: `loopbackExempt` in `src/server.js`, with `proxy.apiKey` set and `trustLoopback` not false.
- teamclaude overwrites `Authorization` with the seat token (`applyAuthHeaders`), so the gateway key Desktop sends can be a dummy.

Steps:
1. Package Desktop. Either add the nmcbride flake as an input and use its module on desktop hosts, or overlay #587988's derivation with `claude-code = pkgs.claude-code` from `pkgs/claude-code`, so Code tab and CLI share our pinned version. Cowork needs the `kvm` group, `vhost_vsock`, QEMU and OVMF; skip it unless wanted.
2. Try it per-user first, with no root file. Help → Troubleshooting → Enable Developer Mode, then Developer → Configure Third-Party Inference. Set provider `gateway`, base URL `http://127.0.0.1:3456` (no `/v1`), any API key, auth scheme `bearer`. This writes `~/.config/Claude-3p/configLibrary/`.
3. Once it works, make it declarative: `/etc/claude-desktop/managed-settings.json` with
   `{"inferenceProvider":"gateway","inferenceGatewayBaseUrl":"http://127.0.0.1:3456","inferenceGatewayApiKey":"teamclaude-loopback"}`.
   - The file must be a regular file, not a symlink, owned by root and not group- or world-writable. `/etc/claude-desktop` must be a root-owned real directory.
   - Use `environment.etc."claude-desktop/managed-settings.json"` with `mode = "0644"`, which makes NixOS copy the file instead of symlinking it. Verify that `/etc/claude-desktop` ends up a real directory.
   - A rejected file disables local config too. The reason is logged to `~/.config/Claude-3p/logs/main.log`; search for `managed-settings.json`.
4. Do not set `managedMcpServers`: it turns on `strictPluginOnlyCustomization: ["mcp"]`, which drops `~/.claude.json` MCP servers (codegraph, claude-mem). Do not set `isLocalDevMcpEnabled: false`.
5. Do not create `/etc/claude-code/managed-settings.json` for this. The CLI reads it too, and it would change the `claude` and `claude-plain` routing.

Untested, check first:
- Whether Desktop accepts a plain `http://` gateway URL.
- Whether it needs `GET /v1/models` (teamclaude forwards it upstream). If the model list is empty, set `inferenceModels`.
- Whether claude.ai OAuth seats accept the requests Desktop's Chat tab sends through teamclaude.

## Route B (shipped): stay signed in to claude.ai, route only the Code tab through the MITM

Verified end to end on tariognatha, 2026-12-14, with Desktop 18.35363.2 and 19.9903.1 on claude-code 2.1.337, and again on 19.9903.1 with 2.1.346.
- `pkgs/claude-desktop/package.nix` patches `localBinaryPath`, so the Code tab runs `pkgs/claude-desktop/teamclaude-cli.nix` instead of a downloaded CLI. The wrapper checks teamclaude, primes the CA with a CONNECT, unsets `ANTHROPIC_BASE_URL` and exports the same `HTTPS_PROXY`, `NODE_EXTRA_CA_CERTS` and `NO_PROXY` as the fish `claude` function. No saved environment is needed.
- Code sessions land on pool seats: on 18.x `teamclaude status` counted them; on 19.x the CLI child's environ carries teamclaude's `HTTPS_PROXY` and CA, and its requests succeed.
- Hooks, advisor and plugins work in Code sessions: `block-env-access.sh` blocked a `.env` read, the `Read(**/.env)` deny held, the advisor answered, and the claude-mem context block appeared.
- `permissions.defaultMode: auto` applies: Desktop logs `[permissionMode] spawn … mode=auto source=settings_default_mode` in `~/.config/Claude/logs/main.log`, and the transcript records `"permissionMode":"auto"`.
- Chat and Cowork still bypass teamclaude and use the signed-in account. Desktop is signed in to a seat that is also in the pool.
- Every new Desktop binary path (each rebuild) shows the "Approve Claude on this computer" dialog once.
- `pkgs/default.nix` passes `--password-store=gnome-libsecret`; without it 19.x warns that it does not save SSH passwords or environment variables and leaves extension secrets unencrypted.
- On a version bump, only minified anchors in `package.nix` break (18→19: `e.Vqt("4273280045")` became `e.Q5t("4273280045")`); `replaceInApp` fails the build when one is missing.
- With `localBinaryPath` set, Desktop treats the CLI as a local override and assumes it supports every version-gated feature (`isResolvedCliAtLeast` returns true). Some checks use the spawned CLI's reported version instead (19.9903.1 gates Code Mode with auto and other features at 2.1.340), so keep `pkgs/claude-code` current.

## Code Mode in Desktop: on, with auto

Verified on tariognatha, 2026-12-14, Desktop 19.9903.1 with claude-code 2.1.346: new Code sessions list only `Poll`, `REPL` and `advisor`, `main.log` logs `mode=auto`, the transcript records `"permissionMode":"auto"`, and the smoke test below passes inside Code Mode. Three conditions, each found by a failing session:
- CLI 2.1.340 or newer. Desktop 19.x checks the spawned CLI's own version for Code Mode with auto; with 2.1.337 sessions reported "Claude Desktop didn't start this session in a way that allows it."
- `CLAUDE_CODE_EXPERIMENTAL_CODE_MODE: "1"` in `~/.claude/settings.json` env. Without it, sessions get the ordinary tools; Desktop reads only that file for the opt-in. Settings env beats process env, so the fish `claude-plain` and the no-CA fallback in `claude` pass `--settings '{"env":{"CLAUDE_CODE_EXPERIMENTAL_CODE_MODE":""}}'` to stay without Code Mode.
- `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` unset. With it set, sessions report "Claude Code couldn't check your plan, or your organization's settings or policy". `settings.json` sets `DISABLE_TELEMETRY`, `DISABLE_ERROR_REPORTING` and `DISABLE_BUG_COMMAND` instead.

The opt-in is stored per account in `~/.config/Claude/claude_desktop_config.json` as `preferences.ccCodeModeWordByAccount` (`4` on in 19.x, `2` in 18.x, `0` off). Desktop clears it when the `settings.json` opt-in disappears and asks again with a "Turn on Code Mode" dialog once it is back.

## claude-mem

- The sync hub path is unaffected: the local worker on `127.0.0.1:37700` syncs to `192.168.82.1:37878` over wg0, whoever the client is.
- Worker env pinning is no gap for Desktop: Code sessions run through the wrapper, which exports the same MITM env as `claude`, so a worker spawned from a Desktop hook routes through teamclaude too (checked in `/proc/<pid>/environ` of a Desktop Code child). No systemd unit was added.
- Remaining gap, older than Desktop: if `claude-plain` spawns the worker first after boot, its observer goes direct to Anthropic.

## Smoke test after install

1. In a Desktop Code session, `/status` shows the Claude Code version and setting sources.
2. `teamclaude status --json | jq .sessions.active` goes up during a Desktop Chat request (Route A) or a Code request (Route B). In teamclaude's log, the request was rewritten, not tunnelled.
3. Hooks fire: the claude-mem context block appears at session start, and reading a `.env` file is blocked by `hooks/block-env-access.sh`. **If user hooks don't run in Desktop, the `.env` block is gone there. That is a security gap, so report it and don't ship.**
4. The statusLine renders. Not documented, so it may not.
5. `tr '\0' '\n' < /proc/$(pgrep -f worker-service.cjs | head -1)/environ | rg 'PROXY|NODE_EXTRA|ANTHROPIC'` shows the intended worker env.
6. The CLI is unchanged: `claude` lists `Poll`, `REPL` and `advisor`; `claude-plain` has no `HTTPS_PROXY` and lists the ordinary tools.
7. Desktop Code Mode with auto: a new Code session lists `Poll`, `REPL` and `advisor`, and `main.log` shows `[permissionMode] spawn … mode=auto`.

## Sources

code.claude.com/docs/en/{desktop,desktop-linux,network-config,code-mode}; claude.com/docs/third-party/claude-desktop/{gateway,configuration-format,code,corporate-launcher}; NixOS/nixpkgs#587988; github.com/nmcbride/claude-desktop-nix; teamclaude 1.1.32 source in the nix store.
