import http from 'node:http';
import {createHash, timingSafeEqual} from 'node:crypto';
import {readFileSync, writeFileSync, renameSync} from 'node:fs';
import {mergeReadings, stateReadings} from './lib.mjs';

const MAX_BODY = 65536;
const digest = (s) => createHash('sha256').update(s).digest();

export function startHub({host, port, token, stateFile, now = Date.now}) {
  let state = {};
  try { state = JSON.parse(readFileSync(stateFile, 'utf8')); } catch (e) { console.error('hub: starting with empty state:', e.message); }
  if (typeof state !== 'object' || state === null || Array.isArray(state)) state = {};
  state = mergeReadings({}, stateReadings(state), Infinity).state;

  const send = (res, status, obj) => {
    res.writeHead(status, {'content-type': 'application/json'});
    res.end(JSON.stringify(obj ?? {}));
  };

  const server = http.createServer((req, res) => {
    if (req.method !== 'POST' || req.url !== '/sync') return send(res, 404);
    const auth = req.headers.authorization ?? '';
    if (!timingSafeEqual(digest(auth), digest('Bearer ' + token))) return send(res, 401);
    let size = 0;
    let tooBig = false;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > MAX_BODY) tooBig = true; else chunks.push(c);
    });
    req.on('end', () => {
      if (tooBig) return send(res, 413);
      let body;
      try { body = JSON.parse(Buffer.concat(chunks).toString()); } catch { return send(res, 400); }
      if (!Array.isArray(body?.readings)) return send(res, 400);
      const {state: next, accepted} = mergeReadings(state, body.readings.filter((r) => r && typeof r === 'object'), now());
      state = next;
      if (accepted.length) {
        try {
          writeFileSync(stateFile + '.tmp', JSON.stringify(state));
          renameSync(stateFile + '.tmp', stateFile);
        } catch (e) { console.error('hub: state write failed:', e.message); }
      }
      send(res, 200, {readings: stateReadings(state)});
    });
  });

  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, host, () => resolve({
      port: server.address().port,
      close: () => new Promise((ok) => { server.close(ok); server.closeAllConnections(); }),
    }));
  });
}
