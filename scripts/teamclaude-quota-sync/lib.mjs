export const BUCKETS = ['unified5h', 'unified7d', 'unified7dSonnet', 'unified7dFable'];

export function readingsFromStatus(status, host) {
  const out = [];
  for (const a of status.accounts ?? []) {
    for (const bucket of BUCKETS) {
      const q = a.quota ?? {};
      const value = q[bucket];
      const seenAt = q[bucket + 'SeenAt'];
      if (value == null || seenAt == null) continue;
      out.push({account: a.name, bucket, value, reset: q[bucket + 'Reset'] ?? null, seenAt, host});
    }
  }
  return out;
}

export function mergeReadings(state, readings, now) {
  const next = structuredClone(state);
  const accepted = [];
  for (const r of readings) {
    if (typeof r.account !== 'string' || r.account in {} || !BUCKETS.includes(r.bucket) || !Number.isFinite(r.value) || !Number.isFinite(r.seenAt) || r.seenAt > now + 60000 || !(r.reset === null || r.reset === undefined || Number.isFinite(r.reset))) continue;
    const cur = next[r.account]?.[r.bucket];
    if (cur && cur.seenAt >= r.seenAt) continue;
    const kept = {account: r.account, bucket: r.bucket, value: r.value, reset: r.reset ?? null, seenAt: r.seenAt, host: String(r.host)};
    (next[r.account] ??= {})[r.bucket] = kept;
    accepted.push(kept);
  }
  return {state: next, accepted};
}

export const stateReadings = (state) => Object.values(state).flatMap((b) => Object.values(b));

export const newSince = (local, sent) =>
  local.filter((r) => r.seenAt > (sent.get(JSON.stringify([r.account, r.bucket])) ?? -Infinity));

export function toInject(merged, local, knownAccounts, now) {
  const inject = new Map();
  const unknown = new Set();
  const have = new Map(local.map((r) => [JSON.stringify([r.account, r.bucket]), r.seenAt]));
  for (const r of merged) {
    if (!knownAccounts.has(r.account)) { unknown.add(r.account); continue; }
    if (r.seenAt <= (have.get(JSON.stringify([r.account, r.bucket])) ?? -Infinity)) continue;
    if (r.reset != null && r.reset <= now) continue;
    if (!inject.has(r.account)) inject.set(r.account, {});
    inject.get(r.account)[r.bucket] = {value: r.value, reset: r.reset, seenAt: r.seenAt};
  }
  return {inject, unknown: [...unknown]};
}
