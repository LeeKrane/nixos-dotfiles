import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import http from 'node:http';
import {startHub} from './hub.mjs';
import {request} from './http.mjs';
import {createAgent} from './agent.mjs';

const listen = (handler, port = 0) => new Promise((ok) => {
  const s = http.createServer(handler);
  s.listen(port, '127.0.0.1', () => ok(s));
});
const close = (s) => new Promise((ok) => { s.close(ok); s.closeAllConnections(); });
const url = (s) => 'http://127.0.0.1:' + s.address().port;

const fakeProxy = async (status) => {
  const injects = [];
  const server = await listen((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      if (req.url === '/teamclaude/status') res.end(JSON.stringify(status));
      else { injects.push(JSON.parse(Buffer.concat(chunks).toString())); res.end('{}'); }
    });
  });
  return {server, injects, url: url(server)};
};
const acct = (name, quota = {}) => ({accounts: [{name, quota}]});
const q5 = {unified5h: 0.4, unified5hReset: 2000, unified5hSeenAt: 1000};
const mkHub = (port = 0) => startHub({host: '127.0.0.1', port, token: 'tok', stateFile: join(mkdtempSync(join(tmpdir(), 'ag-')), 's.json'), now: () => 1500});
const mkAgent = (proxyUrl, hubUrl, host, log = () => {}) => createAgent({proxyUrl, hubUrl, token: 'tok', host, now: () => 1500, log});
const hubState = async (hub) => (await request('http://127.0.0.1:' + hub.port + '/sync', {method: 'POST', headers: {authorization: 'Bearer tok'}, body: {readings: []}})).json.readings;

test('two agents converge', async () => {
  const hub = await mkHub();
  const hubUrl = 'http://127.0.0.1:' + hub.port;
  const a = await fakeProxy(acct('priv', q5));
  const b = await fakeProxy(acct('priv'));
  const agentA = mkAgent(a.url, hubUrl, 'A');
  const agentB = mkAgent(b.url, hubUrl, 'B');
  await agentA.tick();
  await agentB.tick();
  assert.deepEqual(b.injects, [{account: 'priv', buckets: {unified5h: {value: 0.4, reset: 2000, seenAt: 1000}}}]);
  await agentA.tick();
  assert.equal(a.injects.length, 0);
  await Promise.all([close(a.server), close(b.server), hub.close()]);
});

test('agent tick survives hub failure and resends', async () => {
  const dead = await mkHub();
  const port = dead.port;
  await dead.close();
  const a = await fakeProxy(acct('priv', q5));
  const agent = mkAgent(a.url, 'http://127.0.0.1:' + port, 'A');
  await agent.tick();
  const hub = await mkHub(port);
  await agent.tick();
  assert.equal((await hubState(hub)).length, 1);
  await Promise.all([close(a.server), hub.close()]);
});

test('agent tick survives proxy failure', async () => {
  let hits = 0;
  const hub = await listen((req, res) => { hits++; res.end('{}'); });
  const a = await fakeProxy(acct('priv', q5));
  await close(a.server);
  await mkAgent(a.url, url(hub), 'A').tick();
  assert.equal(hits, 0);
  await close(hub);
});

test('agent skips unknown account once', async () => {
  const hub = await mkHub();
  const hubUrl = 'http://127.0.0.1:' + hub.port;
  const a = await fakeProxy(acct('ghost', q5));
  await mkAgent(a.url, hubUrl, 'A').tick();
  await close(a.server);
  const b = await fakeProxy(acct('priv'));
  const logs = [];
  const agentB = mkAgent(b.url, hubUrl, 'B', (m) => logs.push(m));
  await agentB.tick();
  await agentB.tick();
  assert.equal(logs.filter((m) => m.includes('ghost')).length, 1);
  assert.equal(b.injects.length, 0);
  await Promise.all([close(b.server), hub.close()]);
});

test('agent tick survives malformed proxy status', async () => {
  const a = await fakeProxy({accounts: 5});
  const logs = [];
  await mkAgent(a.url, 'http://127.0.0.1:9', 'A', (m) => logs.push(m)).tick();
  assert.equal(logs.length, 1);
  await close(a.server);
});

test('agent tick survives malformed hub reply', async () => {
  const hub = await listen((req, res) => res.end(JSON.stringify({readings: [null]})));
  const a = await fakeProxy(acct('priv', q5));
  const logs = [];
  await mkAgent(a.url, url(hub), 'A', (m) => logs.push(m)).tick();
  assert.equal(logs.length, 1);
  await Promise.all([close(a.server), close(hub)]);
});

test('agent tick survives failing inject', async () => {
  const hub = await mkHub();
  const hubUrl = 'http://127.0.0.1:' + hub.port;
  const a = await fakeProxy(acct('priv', q5));
  await mkAgent(a.url, hubUrl, 'A').tick();
  const b = await listen((req, res) => {
    req.resume();
    if (req.url === '/teamclaude/status') res.end(JSON.stringify(acct('priv')));
    else { res.statusCode = 500; res.end('{}'); }
  });
  const logs = [];
  await mkAgent(url(b), hubUrl, 'B', (m) => logs.push(m)).tick();
  assert.equal(logs.filter((m) => m.includes('inject failed')).length, 1);
  await Promise.all([close(a.server), close(b), hub.close()]);
});
