// Usage: node test-homelab.mjs [<ii root>]   (default: the krane clone)
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { test } from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";

const iiRoot = process.argv[2] ?? `${homedir()}/src/dots-hyprland/dots/.config/quickshell/ii`;
const ctx = vm.createContext({});
vm.runInContext(readFileSync(`${iiRoot}/services/homelab.js`, "utf8"), ctx);
const L = ctx;
const plain = v => JSON.parse(JSON.stringify(v));

const NOW = 1_700_000_000;
const srv = (id, active, extra = {}) => ({ id, active, sub: active, since: NOW - 1000, memory: 1, autostart: true, players: 0, ...extra });
const okBackup = { finished: NOW - 3600, ok: true };
const healthy = () => ({
    spt: srv("spt", "active"),
    hl1: srv("hl1", "active", { players: null }),
    hl2: srv("hl2", "active", { players: null }),
    mc: srv("mc", "active"),
    rust: srv("rust", "active", { players: null }),
    ark: srv("ark", "active", { players: null }),
    wg1: srv("wg1", "active", { players: null }),
    backups: { restic: { ...okBackup }, spt: { ...okBackup } },
});
const up = { taragarmr: true, taronychus: true, tarritator: true, tarronax: true };

test("buttons: stopped states offer start, plus enable-start without autostart", () => {
    for (const active of ["inactive", "failed"]) {
        assert.deepEqual(plain(L.buttons(srv("spt", active, { autostart: true }))), ["start"]);
        assert.deepEqual(plain(L.buttons(srv("spt", active, { autostart: false }))), ["start", "enable-start"]);
    }
});

test("buttons: running states offer restart and stop, plus stop-disable or enable", () => {
    for (const active of ["active", "activating"]) {
        assert.deepEqual(plain(L.buttons(srv("spt", active, { autostart: true }))), ["restart", "stop", "stop-disable"]);
        assert.deepEqual(plain(L.buttons(srv("spt", active, { autostart: false }))), ["restart", "stop", "enable"]);
    }
});

test("needsConfirm: only stop, restart and stop-disable with players", () => {
    const st = healthy();
    const busy = srv("mc", "active", { players: 2 });
    for (const v of ["stop", "restart", "stop-disable"]) {
        assert.equal(L.needsConfirm(v, busy, st), true, v);
        assert.equal(L.needsConfirm(v, srv("mc", "active"), st), false, v);
    }
    for (const v of ["start", "enable", "enable-start"]) assert.equal(L.needsConfirm(v, busy, st), false, v);
});

test("needsConfirm: headless ids follow the SPT player count", () => {
    const st = healthy();
    st.spt.players = 1;
    assert.equal(L.needsConfirm("stop", st.hl1, st), true);
    assert.equal(L.needsConfirm("restart", st.hl2, st), true);
    assert.equal(L.needsConfirm("stop", st.mc, st), false);
    st.spt.players = 0;
    assert.equal(L.needsConfirm("stop", st.hl1, st), false);
});

test("pillState: all healthy is ok", () => {
    assert.equal(L.pillState(healthy(), up, NOW), "ok");
});

test("pillState: no data or hub unreachable is unknown, even with another host down", () => {
    assert.equal(L.pillState(null, up, NOW), "unknown");
    assert.equal(L.pillState(healthy(), { ...up, taragarmr: false, taronychus: false }, NOW), "unknown");
});

test("pillState: non-hub host down while hub answers is bad", () => {
    assert.equal(L.pillState(healthy(), { ...up, tarronax: false }, NOW), "bad");
});

test("pillState: failed unit is bad", () => {
    const st = healthy();
    st.hl1 = srv("hl1", "failed", { players: null });
    assert.equal(L.pillState(st, up, NOW), "bad");
});

test("pillState: failed rust is bad", () => {
    const st = healthy();
    st.rust = srv("rust", "failed", { players: null });
    assert.equal(L.pillState(st, up, NOW), "bad");
});

test("pillState: an id the hub does not report is skipped", () => {
    const st = healthy();
    delete st.ark;
    assert.equal(L.pillState(st, up, NOW), "ok");
});

test("pillState: failed wg1 is bad", () => {
    const st = healthy();
    st.wg1 = srv("wg1", "failed", { players: null });
    assert.equal(L.pillState(st, up, NOW), "bad");
});

test("pillState: failed ark is bad", () => {
    const st = healthy();
    st.ark = srv("ark", "failed", { players: null });
    assert.equal(L.pillState(st, up, NOW), "bad");
});

test("pillState: activating for more than 5 minutes is warn", () => {
    const st = healthy();
    st.spt = srv("spt", "activating", { since: NOW - 301 });
    assert.equal(L.pillState(st, up, NOW), "warn");
    st.spt = srv("spt", "activating", { since: NOW - 299 });
    assert.equal(L.pillState(st, up, NOW), "ok");
});

test("pillState: stopped with autostart on is warn, stopped with autostart off is ok", () => {
    const st = healthy();
    st.mc = srv("mc", "inactive", { autostart: true });
    assert.equal(L.pillState(st, up, NOW), "warn");
    st.mc = srv("mc", "inactive", { autostart: false });
    assert.equal(L.pillState(st, up, NOW), "ok");
});

test("pillState: backup age boundary at 26 hours", () => {
    const st = healthy();
    st.backups.restic.finished = NOW - 26 * 3600 - 1;
    assert.equal(L.pillState(st, up, NOW), "warn");
    st.backups.restic.finished = NOW - 26 * 3600 + 1;
    assert.equal(L.pillState(st, up, NOW), "ok");
});

test("pillState: failed or unknown backup is warn", () => {
    const st = healthy();
    st.backups.spt.ok = false;
    assert.equal(L.pillState(st, up, NOW), "warn");
    const st2 = healthy();
    st2.backups.restic = { finished: null, ok: null };
    assert.equal(L.pillState(st2, up, NOW), "warn");
});
