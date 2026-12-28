import test from 'node:test';
import assert from 'node:assert/strict';
import {updateChoiceSource, widenReceiptChoices} from '../supabase/functions/export-shipment-excel/receipt-choice-display.mjs';

test('width changes only receipt E/F and retains neighboring column properties', () => {
  const xml = '<cols><col min="3" max="5" style="4" width="18"/><col min="6" max="7" style="9" width="13"/></cols><sheetData><row r="6"/></sheetData>';
  const changed = widenReceiptChoices(xml);
  assert.equal(changed, '<cols><col min="3" max="4" style="4" width="18"/><col min="5" max="5" style="4" width="76" customWidth="1"/><col min="6" max="6" style="9" width="76" customWidth="1"/><col min="7" max="7" style="9" width="13"/></cols><sheetData><row r="6"/></sheetData>');
  assert.equal(widenReceiptChoices(changed), changed);
});
test('implicit receipt columns and already-wide columns', () => {
  const source = '<cols><col min="6" max="8" width="90" customWidth="1"/></cols><sheetData/>';
  const expected = '<cols><col min="5" max="5" width="76" customWidth="1"/><col min="6" max="8" width="90" customWidth="1"/></cols><sheetData/>';
  assert.equal(widenReceiptChoices(source), expected);
  assert.equal(widenReceiptChoices('<sheetData/>'), '<cols><col min="5" max="6" width="76" customWidth="1"/></cols><sheetData/>');
});
test('new display retains old choice authentication and canonical ID', () => {
  const old = '[\xb0\xed\xb0\xb4 ';
  const next = '[ID \xb9\xf8\xc8\xa3 ';
  const source = [
    'answer.Add Array(pos, mode, "' + old + '" & ident & "] " & fullName & " | " & fullPhone & " [" & reason & "]")',
    'If Left$(selected, 4) <> "' + old + '" Then Exit Function',
    'If Not ok Then Exit Function',
    '    If Left$(CStr(host.Cells(r, 1).Value2), 1) <> "v" Then Exit Function',
  ].join('\r\n');
  const result = updateChoiceSource(source);
  assert.equal(result.installed, true);
  assert.ok(result.source.includes('"' + next + '" & ident & "] " & fullName & " | " & fullPhone'));
  assert.ok(result.source.includes('If Not ok Then Exit Function\r\n    If Left$(selected, 4) = "' + old + '" Then selected = "' + next + '" & Mid$(selected, 5)'));
  assert.deepEqual(updateChoiceSource(result.source), result);
  assert.deepEqual(updateChoiceSource(source.replace('If Not ok', 'If Not found')), {source:source.replace('If Not ok', 'If Not found'), installed:false});
});
