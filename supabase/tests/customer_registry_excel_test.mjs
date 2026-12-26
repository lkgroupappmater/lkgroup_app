import assert from 'node:assert/strict';
import { strFromU8, strToU8, unzipSync, zipSync } from 'npm:fflate@0.8.2';
import { SaxesParser } from 'npm:saxes@6.0.0';
import { serveExcel } from '../functions/customer-registry-excel/service.mjs';
import { workbook } from '../functions/customer-registry-excel/workbook.mjs';
import { readWorkbook } from '../functions/customer-registry-excel/reader.mjs';
import { candidates, code, plan } from '../functions/customer-registry-excel/review.mjs';

const customer = (n) => ({
  customer_no: n,
  id: 'sample-' + n,
  updated_at: '2026-01-01T00:00:00Z',
  name: 'Test ' + n,
  phone: '020' + String(50000000 + n * 7),
  members: 1,
  shipments: n,
  mismatches: 0,
  version: String(n).padStart(64, 'a'),
});
const rows = Array.from({ length: 151 }, (_, i) => customer(i + 1));
rows[6].name = '테스트 & A';
rows[8].name = '테스트 & A / ລູກຄ້າ';
rows[9].phone = '+856' + rows[6].phone.slice(1);
rows[10].name = '=1+2';
const snapshot = { rows, sources: [], history: [] };
const xlsx = workbook(snapshot).bytes;
const xmlPath = 'xl/worksheets/sheet1.xml';
const line = (n) => readWorkbook(xlsx).find((l) => l.values[1] === code(n));
function patch(bytes, transform) {
  const data = unzipSync(bytes);
  data[xmlPath] = strToU8(transform(strFromU8(data[xmlPath]), data));
  return zipSync(data);
}
const edit = (s, ref, body, type = 'inlineStr') =>
  s.replace(
    new RegExp('<c r="' + ref + '" s="(\\d+)"/>'),
    '<c r="' + ref + '" s="$1" t="' + type + '">' + body + '</c>',
  );
const b64 = (b) => btoa(Array.from(b, (v) => String.fromCharCode(v)).join(''));
const changed = patch(xlsx, (s) => edit(s, 'F' + line(7).row, '<is><t>02012345678 / 01023456789</t></is>'));
Deno.test('Excel package declares its workbook and parts in the correct OPC namespaces', () => {
  // Cell-only readers can accept an invalid package manifest that Excel rejects.
  const files = unzipSync(xlsx);
  const contentTypes = 'http://schemas.openxmlformats.org/package/2006/content-types';
  const relationships = 'http://schemas.openxmlformats.org/package/2006/relationships';
  const overrides = new Map();
  for (const [path, root, uri] of [
    ['[Content_Types].xml', 'Types', contentTypes],
    ['_rels/.rels', 'Relationships', relationships],
    ['xl/_rels/workbook.xml.rels', 'Relationships', relationships],
  ]) {
    const parser = new SaxesParser({ xmlns: true });
    let first = true;
    parser.on('opentag', (tag) => {
      assert.equal(tag.uri, uri, path);
      if (first) assert.equal(tag.local, root, path);
      first = false;
      if (tag.local === 'Override') {
        const part = tag.attributes.PartName.value.slice(1);
        assert.ok(files[part], part);
        overrides.set(part, tag.attributes.ContentType.value);
      }
    });
    parser.write(strFromU8(files[path])).close();
  }
  const prefix = 'application/vnd.openxmlformats-officedocument.spreadsheetml.';
  assert.equal(overrides.get('xl/workbook.xml'), prefix + 'sheet.main+xml');
  assert.equal(overrides.get('xl/styles.xml'), prefix + 'styles+xml');
  for (let i = 1; i <= 4; i++) {
    assert.equal(overrides.get('xl/worksheets/sheet' + i + '.xml'), prefix + 'worksheet+xml');
  }
});

Deno.test('named worksheet, typed cells, country prefixes, identical aliases and no implicit merges', () => {
  const hints = candidates(rows).find((r) => r.customer_no === 7);
  assert.match(hints.remark, /이름 일치/);
  assert.match(hints.remark, /연락처 일치/);
  assert.ok(hints.related.includes(code(9)) && hints.related.includes(code(10)));
  assert.equal(line(11).values[2], '=1+2');
  assert.deepEqual(plan(readWorkbook(xlsx), rows, 'ko').rows, []);
  const converted = patch(xlsx, (s, data) => {
    data['xl/sharedStrings.xml'] = strToU8('<sst><si><r><t>020</t></r><r><t>12345678</t></r></si></sst>');
    return edit(s, 'F' + line(7).row, '<v>0</v>', 's');
  });
  const check = plan(readWorkbook(converted), rows, 'ko');
  assert.equal(check.rows[0].phone, '02012345678');
  assert.equal(check.rows.length, 1);
  assert.equal(plan(readWorkbook(changed), rows, 'ko').rows[0].phone, '02012345678 / 01023456789');
});
Deno.test('reject formulas even when cached, numeric phone cells and broken headers', () => {
  for (const v of ['<v>2012345678</v>', '<f>1+1</f><v>2</v>']) {
    const bad = patch(xlsx, (s) => edit(s, 'F' + line(7).row, v, 'n'));
    assert.equal(plan(readWorkbook(bad), rows, 'ko').errors.length, 1);
  }
  assert.throws(() => readWorkbook(patch(xlsx, (s) => s.replace('검토 그룹', '다른 양식'))), /BAD_FILE/);
  assert.throws(() => readWorkbook(new Uint8Array(100)), /BAD_FILE/);
});
Deno.test('hundreds of edits, arbitrary sort, explicit merge target and invalid combinations', () => {
  const lines = readWorkbook(xlsx).reverse();
  for (const l of lines) l.values[4] = l.values[2] + ' edited';
  assert.equal(plan(lines, rows, 'ko').rows.length, 151);
  const ok = [line(9), line(7)];
  ok[0].values[6] = 'LK 0007';
  assert.equal(plan(ok, rows, 'ko').rows[1].target_id, rows[6].id);
  const invalid = [ok.slice(0, 1), [line(4), line(4)]];
  for (
    const [src, dst, extra] of [[9, 7, 'name'], [7, 9, ''], [7, 1, ''], [7, 7, ''], [9, 7, 'stale'], [
      9,
      7,
      'chain',
    ]]
  ) {
    const a = line(src), b = line(dst);
    a.values[6] = code(dst);
    if (extra === 'name') a.values[4] = 'Other';
    if (extra === 'stale') b.values[12] = 'outdated';
    if (extra === 'chain') b.values[6] = code(5);
    invalid.push([a, b]);
  }
  for (const lines of invalid) {
    const review = plan(lines, rows, 'ko');
    assert.ok(review.errors.length);
    assert.equal(review.rows.length, 0);
  }
});
Deno.test('only approved admins, preview before apply, owner/file/expiry binding, no direct writes', async () => {
  const env = { url: 'https://test.invalid', secret: 'test-only', now: 1000000000 };
  let profile = { role: 'admin' }, owner = 'A', writes = 0, reads = 0;
  env.send = async (url, init) => {
    if (url.endsWith('/auth/v1/user')) return Response.json({ id: owner });
    if (url.includes('/profiles?')) return Response.json([profile]);
    const input = JSON.parse(init.body);
    assert.equal(input.p_owner, owner);
    if (url.endsWith('_snapshot')) {
      reads++;
      return Response.json(snapshot);
    }
    if (url.endsWith('_preview')) return Response.json({ rows: input.p_rows });
    assert.ok(url.endsWith('_apply'));
    writes++;
    return Response.json({ updated_count: 1, merged_count: 0, moved_sources: 0 });
  };
  const call = async (data) =>
    serveExcel(
      new Request(env.url, {
        method: 'POST',
        headers: { Authorization: 'Bearer example' },
        body: JSON.stringify(data),
      }),
      env,
    );
  for (
    profile of [{ role: 'staff' }, { role: 'member' }, { role: 'admin', approval_status: 'pending' }, {
      role: 'admin',
      deleted_at: 1,
    }]
  ) {
    for (const action of ['export', 'preview', 'apply']) assert.equal((await call({ action })).status, 403);
  }
  assert.equal(reads, 0);
  profile = { role: 'admin' };
  assert.equal((await (await call({ action: 'export' })).json()).count, 151);
  const file = b64(changed);
  const preview = await (await call({ action: 'preview', file })).json();
  assert.equal(preview.changes.length, 1);
  assert.ok(preview.token);
  const request = { action: 'apply', file, confirmed: true, token: preview.token, reason: 'Test change' };
  for (const override of [{ reason: ' ' }, { confirmed: false }, { token: 'x' }, { file: b64(xlsx) }]) {
    assert.ok(!(await call({ ...request, ...override })).ok);
  }
  owner = 'B';
  assert.ok(!(await call(request)).ok);
  owner = 'A';
  env.now += 31 * 60 * 1000;
  assert.ok(!(await call(request)).ok);
  env.now -= 31 * 60 * 1000;
  assert.equal(writes, 0);
  assert.ok((await call(request)).ok);
  assert.equal(writes, 1);
  rows[6].version = 'new-version';
  assert.equal((await call(request)).status, 409);
  assert.equal(writes, 1);
});
