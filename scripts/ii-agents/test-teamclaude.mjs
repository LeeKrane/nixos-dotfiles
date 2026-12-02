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

test("splitBlocks aligns blocks to JSON order when the current account is listed first", () => {
    const text = "> b (oauth, prio 1) ok O\n  5h 10%\n\n  a (oauth, prio 0) ok O\n  5h 20%\n";
    const r = plain(T.splitBlocks(text, [acc("a", "O"), acc("b", "O")]));
    assert.match(r[0], /^ {2}a \(/);
    assert.match(r[1], /^> b \(/);
    assert.match(r[1], /5h 10%/);
});

test("splitBlocks gives null for a missing account", () => {
    const text = "> a (oauth, prio 0) ok O\n  x\n";
    const r = plain(T.splitBlocks(text, [acc("a", "O"), acc("zz", "O")]));
    assert.ok(r[0]);
    assert.equal(r[1], null);
});

test("splitBlocks separates duplicate names by org on the header line", () => {
    const text = "> a (oauth, prio 0) ok o1\n  one\n\n  a (oauth, prio 0) ok o2\n  two\n";
    const r = plain(T.splitBlocks(text, [acc("a", "o2"), acc("a", "o1")]));
    assert.match(r[0], /two/);
    assert.match(r[1], /one/);
});

test("splitBlocks gives null for indistinguishable duplicates", () => {
    const text = "> a (oauth, prio 0) ok\n  one\n\n  a (oauth, prio 0) ok\n  two\n";
    const r = plain(T.splitBlocks(text, [acc("a", "o1"), acc("a", "o2")]));
    assert.deepEqual(r, [null, null]);
});

const ESC = String.fromCharCode(27);
const c = (code, s) => `${ESC}[${code}m${s}${ESC}[0m`;

test("splitBlocks matches colored headers and keeps the colors", () => {
    const text = `${c(36, ">")} ${c(1, "a")} ${c(2, "(oauth, prio 0)")} ok O\n  ${c(2, "Session")} x\n`;
    const r = plain(T.splitBlocks(text, [acc("a", "O")]));
    assert.ok(r[0].includes(ESC));
});

test("summaryHtml keeps only Session, Weekly and Usage lines, colored and escaped", () => {
    const block = [`> a (oauth, prio 0) ok O`, `  ${c(2, "Session")} [${c("38;2;35;209;96", "█")}] 80% <b>`, "  Login   refresh", "  Weekly  [██] 86%", "  Usage   1 req & more"].join("\n");
    const h = T.summaryHtml(block);
    assert.equal(h.split("<br>").length, 3);
    assert.ok(h.includes("color:#23d160"));
    assert.ok(h.includes("&lt;b&gt;"));
    assert.ok(h.includes("&amp;"));
    assert.ok(!h.includes("Login"));
    assert.ok(!h.includes(ESC));
});

test("summaryHtml is empty without matching lines", () => {
    assert.equal(T.summaryHtml("> a (x)\n  Login y"), "");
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
    const ok = plain(T.parseResult(0, JSON.stringify({ status: { accounts: [] }, text: "t" })));
    assert.equal(ok.kind, "ok");
    assert.equal(ok.blocks, "t");
    assert.equal(T.parseResult(0, '{"error":"x"}').kind, "error");
    assert.equal(T.parseResult(0, JSON.stringify({ status: {}, text: "t" })).kind, "error");
    const e = plain(T.parseResult(1, "Cannot connect to localhost"));
    assert.equal(e.kind, "error");
    assert.equal(e.message, "Cannot connect to localhost");
});
