// Usage: node test-teamclaude.mjs [<ii root>]   (default: the krane clone)
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { test } from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";

const iiRoot = process.argv[2] ?? `${homedir()}/src/dots-hyprland/dots/.config/quickshell/ii`;
const ctx = vm.createContext({});
vm.runInContext(readFileSync(`${iiRoot}/services/teamclaude.js`, "utf8"), ctx);
const T = ctx;
const plain = v => JSON.parse(JSON.stringify(v));

const acc = (name, orgName, extra = {}) => ({ name, orgName, disabled: false, cordoned: false, priority: 0, ...extra });

const ago = (ms) => new Date(NOW - ms).toISOString();
const NOW = Date.parse("2026-12-04T00:00:00Z");

test("bucketPercent rounds the quota fraction and is null without data", () => {
    assert.equal(T.bucketPercent({ quota: { unified5h: 0.077 } }, "unified5h"), 8);
    assert.equal(T.bucketPercent({ quota: { unified5h: 0 } }, "unified5h"), 0);
    assert.equal(T.bucketPercent({ quota: { unified5h: null } }, "unified5h"), null);
    assert.equal(T.bucketPercent({}, "unified5h"), null);
});

test("formatDuration uses d/h, h/m or m", () => {
    assert.equal(T.formatDuration(41 * 60000), "41m");
    assert.equal(T.formatDuration((2 * 60 + 7) * 60000), "2h7m");
    assert.equal(T.formatDuration((6 * 1440 + 60) * 60000), "6d1h");
    assert.equal(T.formatDuration(-5000), "0m");
});

test("resetIn is empty without a reset time", () => {
    assert.equal(T.resetIn({ quota: { unified5hReset: NOW + 41 * 60000 } }, "unified5h", NOW), "41m");
    assert.equal(T.resetIn({ quota: { unified5hReset: null } }, "unified5h", NOW), "");
});

test("usageText joins requests, tokens and age", () => {
    const u = { totalRequests: 136, totalInputTokens: 410, totalOutputTokens: 57090, lastUsed: ago(47000) };
    assert.equal(T.usageText({ usage: u }, NOW), "136 req, 57.5k tok, last 47s ago");
    assert.equal(T.usageText({ usage: { ...u, totalRequests: 0, totalInputTokens: 0, totalOutputTokens: 0, lastUsed: null } }, NOW), "0 req, 0 tok");
    assert.equal(T.usageText({ usage: { ...u, lastUsed: ago(14 * 60000) } }, NOW).endsWith("last 14m ago"), true);
    assert.equal(T.usageText({}, NOW), "");
});

test("stepPercent clamps to 1-100 and keeps one decimal", () => {
    assert.equal(T.stepPercent(98, 1), 99);
    assert.equal(T.stepPercent(100, 1), 100);
    assert.equal(T.stepPercent(1, -1), 1);
    assert.equal(T.stepPercent(98.5, -1), 97.5);
    assert.equal(T.stepPercent(0.3, -1), 1);
});

test("actionArgs priority keeps negative values as their own argv element", () => {
    const a = acc("a", "O", { priority: -1 });
    assert.deepEqual(plain(T.actionArgs("priority", a, [a, acc("b", "O")], -2)), ["priority", "a", "-2"]);
    const b = acc("b", "O");
    assert.deepEqual(plain(T.actionArgs("priority", b, [a, b], 1)), ["priority", "b", "1"]);
});

test("actionArgs adds --org to all six actions on duplicate names", () => {
    const a1 = acc("a", "o1"), a2 = acc("a", "o2");
    for (const act of ["disable", "enable", "cordon", "uncordon", "priority", "switch"]) {
        const r = plain(T.actionArgs(act, a1, [a1, a2], 3));
        assert.deepEqual(r.slice(-2), ["--org", "o1"], act);
        assert.equal(r[0], act);
    }
});

test("actionArgs blocks disable and cordon on the last usable account only", () => {
    const a = acc("a", "O"), b = acc("b", "O", { disabled: true }), c = acc("c", "O", { cordoned: true });
    assert.equal(T.actionArgs("disable", a, [a, b, c]), null);
    assert.equal(T.actionArgs("cordon", a, [a, b, c]), null);
    assert.deepEqual(plain(T.actionArgs("enable", a, [a, b, c])), ["enable", "a"]);
    assert.deepEqual(plain(T.actionArgs("uncordon", c, [a, b, c])), ["uncordon", "c"]);
    const d = acc("d", "O");
    assert.deepEqual(plain(T.actionArgs("disable", a, [a, b, c, d])), ["disable", "a"]);
});

test("thresholdArg accepts 1-100 with one decimal", () => {
    assert.equal(T.thresholdArg("unified5h", "1"), "unified5h=1");
    assert.equal(T.thresholdArg("unified7d", "100"), "unified7d=100");
    assert.equal(T.thresholdArg("unified7d", "98.5"), "unified7d=98.5");
    for (const bad of ["0", "100.1", "abc", "5.55", ""]) assert.equal(T.thresholdArg("unified7d", bad), null, bad);
});

test("thresholdPercent resolves bucket, default, then global, without float noise", () => {
    assert.equal(T.thresholdPercent({ switchThreshold: 0.98, switchThresholds: null }, "unified5h"), 98);
    const s = { switchThreshold: 0.5, switchThresholds: { unified7d: 0.985, default: 0.9 } };
    assert.equal(T.thresholdPercent(s, "unified7d"), 98.5);
    assert.equal(T.thresholdPercent(s, "unified5h"), 90);
    assert.equal(T.thresholdPercent({ switchThreshold: 0.79 }, "unified5h"), 79);
});

test("parseResult classifies exit code and payload", () => {
    assert.deepEqual(plain(T.parseResult(3, "")), { kind: "missing" });
    assert.equal(T.parseResult(0, JSON.stringify({ accounts: [] })).kind, "ok");
    assert.equal(T.parseResult(0, '{"error":"x"}').kind, "error");
    const e = plain(T.parseResult(1, "Cannot connect to localhost"));
    assert.equal(e.kind, "error");
    assert.equal(e.message, "Cannot connect to localhost");
});

const codex = (extra = {}) => acc("codex", null, { provider: "codex", ...extra });

test("accountsOf splits by provider and treats a missing provider as Claude", () => {
    const a = acc("a", "O"), b = acc("b", "O", { provider: "anthropic" }), c = codex();
    assert.deepEqual(plain(T.accountsOf([a, c, b], "anthropic")).map(x => x.name), ["a", "b"]);
    assert.deepEqual(plain(T.accountsOf([a, c, b], "codex")).map(x => x.name), ["codex"]);
});

test("hasSession needs a 5h reading and a non-Pro Codex plan", () => {
    assert.equal(T.hasSession(acc("a", "O", { quota: { unified5h: 0 } })), true);
    assert.equal(T.hasSession(acc("a", "O", { quota: { unified5h: null } })), false);
    assert.equal(T.hasSession(acc("a", "O", { quota: { unified5h: null, sessionWindowStated: true } })), false);
    assert.equal(T.hasSession(acc("a", "O")), false);
    assert.equal(T.hasSession(codex({ quota: { unified5h: 0.35, planType: "plus" } })), true);
    assert.equal(T.hasSession(codex({ quota: { unified5h: 0, planType: "plus" } })), true);
    assert.equal(T.hasSession(codex({ quota: { unified5h: null, planType: "plus" } })), false);
    assert.equal(T.hasSession(codex({ quota: { unified5h: 0.2, planType: "pro" } })), false);
    assert.equal(T.hasSession(codex()), false);
});

test("percentLevel steps at 75 and 90", () => {
    assert.deepEqual([null, 0, 74, 75, 89, 90, 130].map(p => T.percentLevel(p)),
        ["normal", "normal", "normal", "warn", "warn", "high", "high"]);
});

test("currentClaude ignores a Codex current account", () => {
    assert.equal(T.currentClaude({ currentAccount: "codex", currentAccounts: { anthropic: "a", codex: "codex" } }), "a");
    assert.equal(T.currentClaude({ currentAccount: "codex", currentAccounts: { anthropic: null } }), "");
    assert.equal(T.currentClaude({ currentAccount: "a" }), "");
    assert.equal(T.currentClaude({}), "");
});

test("headerAccount falls back to the first account", () => {
    const a = acc("a", "O"), b = acc("b", "O");
    assert.equal(T.headerAccount([a, b], "b").name, "b");
    assert.equal(T.headerAccount([a, b], "").name, "a");
    assert.equal(T.headerAccount([], "a"), null);
});

test("actionArgs guards the last usable account per provider", () => {
    const a = acc("a", "O"), b = acc("b", "O", { disabled: true }), c = codex();
    assert.equal(T.actionArgs("disable", a, [a, b, c]), null);
    assert.equal(T.actionArgs("cordon", a, [a, b, c]), null);
});
