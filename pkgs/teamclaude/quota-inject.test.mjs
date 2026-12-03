import test, {before, after} from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import {spawn} from 'node:child_process';
import {mkdtempSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

const {request} = await import(process.env.QUOTA_SYNC_HTTP);

const freePort = () => new Promise((resolve) => {
  const s = net.createServer().listen(0, '127.0.0.1', () => { const {port} = s.address(); s.close(() => resolve(port)); });
});

let child, base;
const now = Date.now();
const inject = (account, value, seenAt) => request(base + '/teamclaude/quota/inject', {
  method: 'POST',
  body: {account, buckets: {unified7d: {value, reset: now + 86400000, seenAt}}},
});
const quota = async () => (await request(base + '/teamclaude/status')).json.accounts.find((a) => a.name === 'priv').quota;

before(async () => {
  const home = mkdtempSync(join(tmpdir(), 'tc-'));
  const port = await freePort();
  const config = join(home, 'teamclaude.json');
  writeFileSync(config, JSON.stringify({
    proxy: {port},
    upstream: 'http://127.0.0.1:1',
    autoUpdate: false,
    accounts: [{name: 'priv', type: 'oauth', accessToken: 'dummy', longLived: true, expiresAt: now + 30 * 86400000}],
  }));
  base = 'http://127.0.0.1:' + port;
  child = spawn(process.execPath, [join(process.env.TEAMCLAUDE_SRC, 'index.js'), 'server', '--headless'], {
    env: {...process.env, HOME: home, XDG_CONFIG_HOME: home, TEAMCLAUDE_CONFIG: config, TEAMCLAUDE_DISABLE_AUTOUPDATE: '1'},
    stdio: 'inherit',
  });
  for (let i = 0; i < 100; i++) {
    try { if ((await request(base + '/teamclaude/status', {timeoutMs: 500})).status === 200) return; } catch {}
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('teamclaude did not start');
});

after(() => child?.kill());

test('inject applies newer reading', async () => {
  const r = await inject('priv', 0.5, now - 1000);
  assert.equal(r.status, 200);
  assert.deepEqual(r.json, {applied: ['unified7d'], skipped: []});
  const q = await quota();
  assert.equal(q.unified7d, 0.5);
  assert.equal(q.unified7dSeenAt, now - 1000);
});

test('inject ignores older reading', async () => {
  const r = await inject('priv', 0.9, now - 5000);
  assert.deepEqual(r.json, {applied: [], skipped: ['unified7d']});
  assert.equal((await quota()).unified7d, 0.5);
});

test('inject unknown account', async () => {
  assert.equal((await inject('ghost', 0.1, now)).status, 404);
});
