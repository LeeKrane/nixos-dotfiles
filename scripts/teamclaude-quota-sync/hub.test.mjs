import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import nodeHttp from 'node:http';
import {startHub} from './hub.mjs';
import {request} from './http.mjs';

const r = (o = {}) => ({account: 'priv', bucket: 'unified5h', value: 0.4, reset: 2000, seenAt: 1000, host: 'A', ...o});
const mk = (stateFile = join(mkdtempSync(join(tmpdir(), 'hub-')), 's.json')) =>
  startHub({host: '127.0.0.1', port: 0, token: 'tok', stateFile, now: () => 5000}).then((hub) => ({hub, stateFile}));
const sync = (hub, body, token = 'tok', method = 'POST', path = '/sync') =>
  request(`http://127.0.0.1:${hub.port}${path}`, {method, headers: token ? {authorization: 'Bearer ' + token} : {}, body});

test('hub merges and returns full state', async () => {
  const {hub} = await mk();
  await sync(hub, {readings: [r()]});
  const res = await sync(hub, {readings: []});
  assert.equal(res.status, 200);
  assert.deepEqual(res.json.readings, [r()]);
  await hub.close();
});

test('hub rejects bad requests', async () => {
  const {hub} = await mk();
  await sync(hub, {readings: [r()]});
  assert.equal((await sync(hub, {readings: []}, null)).status, 401);
  assert.equal((await sync(hub, {readings: []}, 'bad')).status, 401);
  const raw = (body) => new Promise((ok) => {
    const q = nodeHttp.request({host: '127.0.0.1', port: hub.port, method: 'POST', path: '/sync', headers: {authorization: 'Bearer tok'}}, (s) => { s.resume(); ok(s.statusCode); });
    q.end(body);
  });
  assert.equal(await raw('not json'), 400);
  assert.equal((await sync(hub, {readings: 5})).status, 400);
  assert.equal((await sync(hub, {readings: [], pad: 'x'.repeat(70000)})).status, 413);
  assert.equal((await sync(hub, undefined, 'tok', 'GET')).status, 404);
  assert.deepEqual((await sync(hub, {readings: []})).json.readings, [r()]);
  await hub.close();
});

test('hub persists across restart', async () => {
  const {hub, stateFile} = await mk();
  await sync(hub, {readings: [r()]});
  await hub.close();
  const {hub: h2} = await mk(stateFile);
  assert.deepEqual((await sync(h2, {readings: []})).json.readings, [r()]);
  await h2.close();
});

test('hub survives corrupt state file', async () => {
  const f = join(mkdtempSync(join(tmpdir(), 'hub-')), 's.json');
  writeFileSync(f, '{');
  const {hub} = await mk(f);
  assert.deepEqual((await sync(hub, {readings: []})).json.readings, []);
  await hub.close();
});
test('hub survives wrong-shape state file', async () => {
  const stateFile = join(mkdtempSync(join(tmpdir(), 'hub-')), 's.json');
  writeFileSync(stateFile, '{"a":null}');
  const hub = await startHub({host: '127.0.0.1', port: 0, token: 'tok', stateFile});
  const res = await request('http://127.0.0.1:' + hub.port + '/sync', {method: 'POST', headers: {authorization: 'Bearer tok'}, body: {readings: []}});
  assert.deepEqual(res.json.readings, []);
  await hub.close();
});
