#!/usr/bin/env node
import {readFileSync} from 'node:fs';
import {createAgent} from './agent.mjs';
import {startHub} from './hub.mjs';

const env = process.env;
const [mode] = process.argv.slice(2);
const fail = (msg) => { console.error('teamclaude-quota-sync: ' + msg); process.exit(1); };
if (mode !== 'agent' && mode !== 'hub') fail('usage: teamclaude-quota-sync agent|hub');
const token = readFileSync(env.TQS_TOKEN_FILE ?? fail('TQS_TOKEN_FILE required'), 'utf8').trim();
if (!token) fail('empty token');

if (mode === 'hub') {
  await startHub({host: env.TQS_LISTEN_HOST, port: Number(env.TQS_LISTEN_PORT), token, stateFile: env.TQS_STATE_FILE});
} else {
  const agent = createAgent({proxyUrl: env.TQS_PROXY_URL ?? 'http://127.0.0.1:3456', hubUrl: env.TQS_HUB_URL, token, host: env.TQS_HOST});
  let busy = false;
  setInterval(async () => {
    if (busy) return;
    busy = true;
    try { await agent.tick(); } finally { busy = false; }
  }, 6000);
}
