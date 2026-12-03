import test from 'node:test';
import assert from 'node:assert/strict';
import {readingsFromStatus, mergeReadings, newSince, toInject} from './lib.mjs';

const r = (o = {}) => ({account: 'priv', bucket: 'unified5h', value: 0.4, reset: 2000, seenAt: 1000, host: 'h1', ...o});
const st = (...rs) => mergeReadings({}, rs, 1e9).state;

test('readingsFromStatus', () => {
  const status = {accounts: [{name: 'priv', quota: {unified5h: 0.4, unified5hReset: 2000, unified5hSeenAt: 1000, unified7d: null, unified7dSeenAt: null}}]};
  assert.deepEqual(readingsFromStatus(status, 'h1'), [r()]);
});

test('mergeReadings keeps newest', () => {
  const s = st(r());
  assert.deepEqual(mergeReadings(s, [r({seenAt: 900, value: 0.1})], 1e9).accepted, []);
  const m = mergeReadings(s, [r({seenAt: 1100, value: 0.9})], 1e9);
  assert.equal(m.accepted.length, 1);
  assert.equal(m.state.priv.unified5h.value, 0.9);
  assert.equal(s.priv.unified5h.value, 0.4);
});

test('mergeReadings tie keeps stored', () => {
  const m = mergeReadings(st(r()), [r({value: 0.9})], 1e9);
  assert.equal(m.state.priv.unified5h.value, 0.4);
  assert.deepEqual(m.accepted, []);
});

test('mergeReadings rejects future', () => {
  assert.deepEqual(mergeReadings({}, [r({seenAt: 60001})], 0).accepted, []);
  assert.equal(mergeReadings({}, [r({seenAt: 60000})], 0).accepted.length, 1);
});

test('mergeReadings rejects bad input', () => {
  const bad = [r({bucket: 'scopedWeekly'}), r({value: NaN}), r({seenAt: 'x'})];
  assert.deepEqual(mergeReadings({}, bad, 1e9).accepted, []);
});

test('mergeReadings rejects prototype account names', () => {
  const bad = ['__proto__', 'constructor', 'toString', 7].map((account) => r({account}));
  assert.deepEqual(mergeReadings({}, bad, 1e9).accepted, []);
  assert.equal({}.unified5h, undefined);
  assert.equal(Object.prototype.unified5h, undefined);
});

test('newSince', () => {
  const sent = new Map([[JSON.stringify(['priv', 'unified5h']), 1000]]);
  assert.deepEqual(newSince([r()], sent), []);
  assert.equal(newSince([r({seenAt: 1001})], sent).length, 1);
  assert.equal(newSince([r()], new Map()).length, 1);
});

test('toInject skips equal seenAt', () => {
  assert.equal(toInject([r()], [r()], new Set(['priv']), 1500).inject.size, 0);
});

test('toInject skips past reset', () => {
  const m = r({seenAt: 2000, reset: 500});
  assert.equal(toInject([m], [r()], new Set(['priv']), 1000).inject.size, 0);
});

test('toInject injects newer', () => {
  const m = r({bucket: 'unified7d', seenAt: 2000, reset: 9999});
  const l = r({bucket: 'unified7d', seenAt: 1000});
  const out = toInject([m], [l], new Set(['priv']), 1500);
  assert.deepEqual(out.inject.get('priv').unified7d, {value: 0.4, reset: 9999, seenAt: 2000});
  const n = toInject([{...m, reset: null}], [l], new Set(['priv']), 1500);
  assert.equal(n.inject.get('priv').unified7d.reset, null);
});

test('toInject reports unknown account', () => {
  const out = toInject([r({account: 'ghost'})], [], new Set(['priv']), 1500);
  assert.deepEqual(out.unknown, ['ghost']);
  assert.equal(out.inject.size, 0);
});
test('mergeReadings stores only known fields and rejects bad reset', () => {
  const m = mergeReadings({}, [r({extra: 'x', seenAt: 1100}), r({bucket: 'unified7d', reset: 'soon'})], 1e9);
  assert.equal(m.accepted.length, 1);
  assert.deepEqual(Object.keys(m.accepted[0]).sort(), ['account', 'bucket', 'host', 'reset', 'seenAt', 'value']);
});
