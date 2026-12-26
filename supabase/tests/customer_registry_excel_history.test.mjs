import assert from 'node:assert/strict';
import test from 'node:test';
import { candidates, code, message, plan } from '../functions/customer-registry-excel/review.mjs';

function customer(customer_no, name) {
  return {
    customer_no,
    name,
    phone: '',
    id: `synthetic-${customer_no}`,
    version: `version-${customer_no}`,
    updated_at: '2000-01-01T00:00:00Z',
  };
}

const low = customer(801, 'Synthetic Acorn');
const marked = customer(802, '수취인 불명 / Synthetic Acorn');
const high = customer(803, 'Synthetic Pine');

// Each entry holds a customer, the value typed in G and optional changes by column.
function review(...entries) {
  const lines = entries.map(([c, target = '', cells = {}], index) => {
    const values = Array(13).fill('');
    values[1] = code(c.customer_no);
    values[2] = c.name;
    values[3] = c.phone;
    values[6] = target;
    values[12] = c.version;
    for (const [letter, value] of Object.entries(cells)) values[letter.charCodeAt(0) - 65] = value;
    return { row: index + 2, values };
  });
  return plan(lines, entries.map(([c]) => c), 'ko');
}

function blocked(reason, ...entries) {
  const result = review(...entries);
  assert.deepEqual(result.rows, []);
  assert.ok(result.errors.some((error) => error.message === message(reason, 'ko')), reason);
}

test('shared G keeps the lowest ID once and previews only retiring rows', () => {
  const shared = review([marked, 'LK 0801'], [low, '801'], [high, 'lk0801']);
  const original = review([marked, 'LK 0801'], [low], [high, 'LK 0801']);
  assert.deepEqual(shared.errors, []);
  assert.deepEqual(shared.rows, original.rows);
  assert.deepEqual(shared.rows.map((r) => [r.id, r.target_id, r.name]), [
    [low.id, low.id, low.name],
    [marked.id, low.id, marked.name],
    [high.id, low.id, high.name],
  ]);
  const recovered = [{ before: 'TEST 9802', after: 'TEST 9801' }];
  const summary = shared.summarize([{ ...low, recovered }]);
  assert.deepEqual(summary.map((r) => [r.row, r.action, r.code, r.target]), [
    [2, 'merge', 'LK 0802', 'LK 0801'],
    [4, 'merge', 'LK 0803', 'LK 0801'],
  ]);
  assert.deepEqual(summary[0].recovered, recovered);
  assert.deepEqual(summary, original.summarize([{ ...low, recovered }]));
});

test('a marked lowest ID may survive without an edit to the original row', () => {
  const result = review([marked, 'LK 0802'], [high, 'LK 0802']);
  assert.deepEqual(result.errors, []);
  assert.deepEqual(result.rows.map((r) => r.target_id), [marked.id, marked.id]);
  const [change] = result.summarize([{ ...marked, name: 'Synthetic Acorn / Synthetic Pine' }]);
  assert.equal(change.target_name, marked.name);
  assert.equal(change.new_name, 'Synthetic Acorn / Synthetic Pine');
});

test('ordinary groups support both G conventions and untouched rows remain inert', () => {
  const result = review([low, 'LK 0801'], [high, 'LK 0801'], [marked]);
  assert.deepEqual(result.errors, []);
  assert.deepEqual(result.rows, review([low], [high, '801']).rows);
  assert.deepEqual(result.rows.map((r) => r.id), [low.id, high.id]);
  assert.equal(result.summarize([low]).length, 1);
  assert.deepEqual(review([low], [marked]).rows, []);
});

test('unknown labels and placeholders do not link unrelated recipients', () => {
  const result = candidates([
    low, marked, customer(804, '수취인불명 / Synthetic River'),
    customer(805, '수취인 불명'), customer(806, '히 수취인 불명 / ????'),
    customer(807, '수취인 불명 / ???'), customer(808, '수취인 불명 / ****'),
  ]);
  const byNumber = new Map(result.map((c) => [c.customer_no, c]));
  assert.equal(byNumber.get(801).related, 'LK 0802');
  assert.equal(byNumber.get(802).related, 'LK 0801');
  assert.match(byNumber.get(802).remark, /수취인 불명 이력/);
  for (const id of [804, 805, 806, 807, 808]) assert.equal(byNumber.get(id).related, '');
});

test('stale versions on either side block the whole review', () => {
  blocked('RECORD_CHANGED', [low], [marked, '801', { M: 'stale' }]);
  blocked('RECORD_CHANGED', [low, '801', { M: 'stale' }], [marked, '801']);
  blocked('RECORD_CHANGED', [low, '', { M: 'stale' }], [marked, '801']);
});

test('self-only, missing, higher and reserved targets remain invalid', () => {
  blocked('TARGET', [low, '801']);
  blocked('TARGET', [marked, '801']);
  blocked('LOWEST_CUSTOMER_ID_REQUIRED', [low, '802'], [marked, '802']);
  for (const id of [1, 2]) {
    const reserved = customer(id, 'Reserved');
    blocked('RESERVED_CUSTOMER_ID', [reserved, code(id)], [marked, code(id)]);
  }
});

test('merges cannot rewrite source information or combine edits and merges', () => {
  blocked('READ_ONLY', [low], [marked, '801', { B: 'LK 0809' }]);
  blocked('DUP_ID', [low], [marked, '801', { B: 'LK 0801' }]);
  blocked('READ_ONLY', [low], [marked, '801', { C: 'Synthetic Acorn' }]);
  blocked('DUP_ID', [low], [marked, '801'], [marked, '801']);
  blocked('UNKNOWN_CUSTOMER_NAME', [low, '', { E: marked.name }]);
  blocked('BULK_SELECTION_INVALID', [low], [marked, '801', { E: 'Synthetic Cedar' }]);
  blocked('BULK_SELECTION_INVALID', [low, '', { E: 'Synthetic Cedar' }], [marked, '801']);
  blocked('BULK_SELECTION_INVALID', [low, '801', { E: 'Synthetic Cedar' }], [marked, '801']);
});

test('a self reference on a valid target cannot conceal a chain or a cycle', () => {
  blocked('BULK_SELECTION_INVALID', [low, '801'], [marked, '801'], [high, '802']);
  blocked('BULK_SELECTION_INVALID', [low, '802'], [marked, '801']);
});

test('missing digits are flagged only for matching names, even across multiple numbers', () => {
  const known = { ...low, phone: '010-1234-5678 / 020-9876-5432' };
  const compare = (phone, name = low.name) =>
    candidates([known, { ...high, phone, name }]).map(r => r.remark);
  for (const p of ['0101234567', '010134578', '020876532']) {
    for (const note of compare(p)) assert.match(note, /번호 1~2자리 누락/);
  }
  for (const notes of [compare('010134578', 'New name'), compare('010876543'), compare('01012345678')]) {
    for (const note of notes) assert.doesNotMatch(note, /번호 1~2자리 누락/);
  }
});
