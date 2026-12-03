import {request} from './http.mjs';
import {readingsFromStatus, newSince, toInject} from './lib.mjs';

export function createAgent({proxyUrl, hubUrl, token, host, now = Date.now, log = console.error}) {
  const sent = new Map();
  const warned = new Set();

  async function run() {
    let status;
    try {
      const res = await request(proxyUrl + '/teamclaude/status');
      if (res.status !== 200 || !res.json) throw new Error('status ' + res.status);
      status = res.json;
    } catch (e) { return log('agent: proxy status failed: ' + e.message); }

    const local = readingsFromStatus(status, host);
    const fresh = newSince(local, sent);
    let merged;
    try {
      const res = await request(hubUrl + '/sync', {method: 'POST', headers: {authorization: 'Bearer ' + token}, body: {readings: fresh}});
      if (res.status !== 200 || !Array.isArray(res.json?.readings)) throw new Error('status ' + res.status);
      merged = res.json.readings;
    } catch (e) { return log('agent: hub sync failed: ' + e.message); }
    for (const r of fresh) sent.set(JSON.stringify([r.account, r.bucket]), r.seenAt);

    const known = new Set((status.accounts ?? []).map((a) => a.name));
    const {inject, unknown} = toInject(merged, local, known, now());
    for (const name of unknown) {
      if (!warned.has(name)) { warned.add(name); log('agent: unknown account ' + name); }
    }
    for (const [account, buckets] of inject) {
      try {
        const res = await request(proxyUrl + '/teamclaude/quota/inject', {method: 'POST', body: {account, buckets}});
        if (res.status !== 200) throw new Error('status ' + res.status);
        for (const [bucket, b] of Object.entries(buckets)) sent.set(JSON.stringify([account, bucket]), b.seenAt);
      } catch (e) { log('agent: inject failed for ' + account + ': ' + e.message); }
    }
  }

  async function tick() {
    try { await run(); } catch (e) { log('agent: tick failed: ' + e.message); }
  }

  return {tick};
}
