import http from 'node:http';

export const request = (url, {method = 'GET', headers = {}, body, timeoutMs = 5000} = {}) => new Promise((resolve, reject) => {
  const payload = body === undefined ? null : JSON.stringify(body);
  const h = payload === null ? headers : {'content-type': 'application/json', 'content-length': Buffer.byteLength(payload), ...headers};
  const req = http.request(url, {method, headers: h, timeout: timeoutMs}, (res) => {
    const chunks = [];
    res.on('data', (c) => chunks.push(c));
    res.on('end', () => {
      let json = null;
      try { json = JSON.parse(Buffer.concat(chunks).toString()); } catch {}
      resolve({status: res.statusCode, json});
    });
    res.on('error', reject);
  });
  req.on('timeout', () => req.destroy(new Error('timeout')));
  req.on('error', reject);
  req.end(payload);
});
