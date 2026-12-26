import { workbook } from './workbook.mjs';
import { MAX_BYTES, readWorkbook } from './reader.mjs';
import { message, plan } from './review.mjs';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Cache-Control': 'no-store',
};
const json = (body, status = 200) => Response.json(body, { status, headers: cors });
const encode = (v) => new TextEncoder().encode(v);
function base64(bytes) {
  let raw = '';
  for (let offset = 0; offset < bytes.length; offset += 16384) {
    raw += String.fromCharCode(...bytes.subarray(offset, offset + 16384));
  }
  return btoa(raw);
}
function from64(s) {
  if (!s || typeof s !== 'string' || s.length > Math.ceil(MAX_BYTES / 3) * 4) throw Error('BAD_FILE');
  try {
    const raw = atob(s), out = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
    return out;
  } catch {
    throw Error('BAD_FILE');
  }
}
async function payload(req) {
  const reader = req.body?.getReader();
  if (!reader) throw Error('BAD_FILE');
  const decoder = new TextDecoder();
  let size = 0, raw = '';
  while (true) {
    const chunk = await reader.read();
    if (chunk.done) break;
    size += chunk.value.length;
    if (size > 7 * 1024 * 1024) {
      await reader.cancel();
      throw Error('TOO_BIG');
    }
    raw += decoder.decode(chunk.value, { stream: true });
  }
  try {
    return JSON.parse(raw + decoder.decode());
  } catch {
    throw Error('BAD_FILE');
  }
}

// Bind an approval to the calling administrator, exact file and DB-validated
// before/after values. No workbook, review token or customer data is stored here.
async function proof(secret, owner, bytes, rows, changes, token, now) {
  const until = token == null ? now + 30 * 60 * 1000 : Number(String(token).split('.')[0]);
  if (!Number.isSafeInteger(until) || until < now) throw Error('REVIEW');
  const buffer = await crypto.subtle.digest('SHA-256', bytes);
  const data = encode(
    JSON.stringify(['lk-registry-xlsx-v1', owner, until, base64(new Uint8Array(buffer)), rows, changes]),
  );
  const key = await crypto.subtle.importKey('raw', encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, [
    'sign',
    'verify',
  ]);
  if (token == null) return until + '.' + base64(new Uint8Array(await crypto.subtle.sign('HMAC', key, data)));
  const parts = String(token).split('.');
  if (
    parts.length !== 2 || parts[1].length !== 44 ||
    !await crypto.subtle.verify('HMAC', key, from64(parts[1]), data)
  ) throw Error('REVIEW');
  return token;
}
const dbErrors =
  /^(FORBIDDEN|RECORD_CHANGED|SEPARATE_CUSTOMER_IDS|DUPLICATE_RECORD|RESERVED_CUSTOMER_ID|LOWEST_CUSTOMER_ID_REQUIRED|COMBINED_CONTACT_TOO_LONG|BULK_SELECTION_INVALID|INVALID_CUSTOMER_ID|UNKNOWN_CUSTOMER_NAME)(?::(\d+))?$/;
const fileErrors = new Set(['BAD_FILE', 'TOO_BIG', 'FORBIDDEN', 'REVIEW']);

export async function serveExcel(req, { url, secret, send = fetch, now = Date.now() }) {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ error: 'POST' }, 405);
  let lang = 'ko';
  try {
    const auth = req.headers.get('Authorization');
    if (!auth || !/^Bearer \S+$/i.test(auth)) throw Error('FORBIDDEN');
    if (!url || !secret) throw Error('SERVER');
    const verified = await send(url + '/auth/v1/user', { headers: { apikey: secret, Authorization: auth } });
    const owner = verified.ok ? (await verified.json()).id : null;
    if (!owner) throw Error('FORBIDDEN');
    const headers = { apikey: secret, Authorization: 'Bearer ' + secret, 'Content-Type': 'application/json' };
    const result = await send(
      url + '/rest/v1/profiles?id=eq.' + encodeURIComponent(owner) +
        '&select=role,approval_status,deletion_status,deleted_at',
      { headers },
    );
    if (!result.ok) throw Error('SERVER');
    const [p] = await result.json();
    if (
      !p || p.deleted_at || (p.deletion_status ?? 'active') !== 'active' ||
      (p.approval_status ?? 'approved') !== 'approved' || p.role !== 'admin'
    ) throw Error('FORBIDDEN');

    const input = await payload(req);
    if (!input || !['export', 'preview', 'apply'].includes(input.action)) throw Error('BAD_FILE');
    const { action } = input;
    lang = input.lang;
    async function rpc(name, fields) {
      const response = await send(url + '/rest/v1/rpc/customer_registry_excel_' + name, {
        method: 'POST',
        headers,
        body: JSON.stringify({ p_owner: owner, ...fields }),
      });
      const data = await response.json();
      if (!response.ok) throw Error(dbErrors.test(data?.message) ? data.message : 'SERVER');
      return data;
    }
    if (action === 'export') {
      const snapshot = await rpc('snapshot', { p_history: true });
      const { bytes, count, candidates } = workbook(snapshot, new Date(now));
      if (bytes.length > MAX_BYTES) throw Error('TOO_BIG');
      const stamp = new Date(now + 7 * 3600e3).toISOString().slice(0, 19).replace(/[-:]/g, '').replace(
        'T',
        '_',
      );
      return json({ file: base64(bytes), filename: 'LK_Customer_ID_' + stamp + '.xlsx', count, candidates });
    }

    const reason = typeof input.reason === 'string' ? input.reason.trim() : '';
    const apply = action === 'apply';
    if (
      apply &&
      (input.confirmed !== true || !reason || reason.length > 500 || typeof input.token !== 'string' ||
        input.token.length > 80)
    ) throw Error('REVIEW');
    const bytes = from64(input.file);
    const lines = readWorkbook(bytes);
    const { rows } = await rpc('snapshot', { p_history: false });
    const review = plan(lines, rows, lang);
    let changes = [], token = '';
    if (review.rows.length) {
      try {
        const checked = await rpc('preview', { p_rows: review.rows });
        // Bind each affected shipment group to the same signed preview as its ID.
        // Re-reading under the SQL locks rejects stale invoice/link changes.
        const survivors = new Map(checked.rows.map((r) => [r.customer_no, r]));
        for (const item of review.rows) {
          if (item.id !== item.target_id) continue;
          const affected = survivors.get(item.customer_no)?.recovered;
          if (affected?.length) item.recovered = affected;
        }
        changes = review.summarize(checked.rows);
      } catch (e) {
        const match = dbErrors.exec(e.message);
        if (!match || match[1] === 'FORBIDDEN') throw e;
        review.dbError(match[1], Number(match[2]));
      }
    }
    if (changes.length && !review.errors.length) {
      token = await proof(secret, owner, bytes, review.rows, changes, apply ? input.token : null, now);
    }
    if (!apply) return json({ changes, errors: review.errors, token });
    if (!token) throw Error('RECORD_CHANGED');
    return json(await rpc('apply', { p_rows: review.rows, p_reason: reason }));
  } catch (e) {
    const key = dbErrors.exec(e.message)?.[1] || (fileErrors.has(e.message) ? e.message : 'SERVER');
    const status = key === 'FORBIDDEN'
      ? 403
      : key === 'SERVER'
      ? 500
      : key === 'TOO_BIG'
      ? 413
      : key === 'RECORD_CHANGED'
      ? 409
      : 400;
    return json({ error: message(key, lang) }, status);
  }
}
