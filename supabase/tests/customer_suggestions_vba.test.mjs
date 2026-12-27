import test from 'node:test';
import assert from 'node:assert/strict';
import { bindCustomerSuggestions } from '../functions/export-shipment-excel/customer-suggestions.mjs';
import { compressVba, decompressVba, readCompound, writeCompound, upgradeStatementMacros } from '../functions/export-shipment-excel/statement-macros.mjs';

const bytes = s => Uint8Array.from(s, ch => ch.charCodeAt(0));
const asSource = b => Buffer.from(b).toString('latin1');
const old = 'Option Explicit\r\n\' \xb0\xed\xb0\xb4\r\n' +
  'Private Sub Workbook_SheetChange(ByVal Sh As Object, ByVal Target As Range)\r\n' +
  '    LKInvoiceChanged Sh, Target\r\nEnd Sub\r\n';
const original = bytes(old);
const src = asSource(bindCustomerSuggestions(original));
test('preserves CP949 and existing event, inserts one safe hook, emits valid-sized VBA lines', () => {
  assert.ok(src.startsWith(old.replace('    LKInvoiceChanged', '    LKCustomerSuggestions Sh, Target\r\n    LKInvoiceChanged')));
  assert.equal(src.match(/Sub Workbook_SheetChange/gi).length, 1);
  assert.equal(bindCustomerSuggestions(bytes(src)), null);
  assert.ok(src.split('\r\n').every(line => line.length < 1024 && !line.includes('\n')));
  assert.ok(/^[\x00-\x7f]*$/.test(src.slice(src.indexOf('LK_CUSTOMER_SUGGESTIONS_V1'))));
  assert.deepEqual(decompressVba(compressVba(bytes(src))), bytes(src));
  assert.match(asSource(bindCustomerSuggestions(bytes('Option Explicit\r\n'))), /Sub Workbook_SheetChange/);
  assert.match(asSource(bindCustomerSuggestions(bytes(old.replaceAll('Sh As', 'sheet As').replace('Target As Range', 'rng As Excel.Range')))), /LKCustomerSuggestions sheet, rng/);
  assert.throws(() => bindCustomerSuggestions(bytes(old + old)), /Unrecognized/);
  assert.throws(() => bindCustomerSuggestions(bytes(old.replace('Target As Range', 'Target As Object'))), /Unrecognized/);
});

test('only affected receipt rows, one registry scan per paste, no edits or external dependencies', () => {
  assert.match(src, /Intersect\(target, sh.Range\("E6:F1005"\)\)/);
  assert.match(src, /If changed Is Nothing Then Exit Sub/);
  assert.match(src, /registry.Range\("G6:J" & registryLast\).Value2/);
  assert.equal(src.match(/To UBound\(records, 1\)/g).length, 1);
  assert.ok(src.indexOf('NextRecord:') < src.indexOf('For Each area In changed.Areas'));
  assert.match(src, /If Not seen\(i\) Then/);
  assert.match(src, /SafeExit:\r\n    Application.EnableEvents = oldEvents/);
  const writeSnapshot='ws.Cells(r, 68).Value2 = snapshot';
  assert.equal(src.split(writeSnapshot).length,2);
  assert.doesNotMatch(src.replace(writeSnapshot,''), /\.(Value2?|Formula\w*|Style|Font|Interior)\s*=|InputBox|CreateObject|Select Case Q|Range\("Q/i);
  assert.match(src, /pastedPhones.NumberFormat = "@"/);
  assert.match(src, /If cell.Validation.InputTitle <> helpTitle Then Exit Function/);
  assert.match(src, /\.ShowError = False/);
  assert.match(src, /\.InCellDropdown = True/);
  assert.match(src, /\.ShowInput = True/);
});
test('exact pairs bypass suggestions, deletion matching takes precedence, shared or protected IDs are flagged', () => {
  assert.match(src, /If matched Then\s+hasPair = True\s+GoTo NextPhone/);
  assert.match(src, /If hasPair Then nameList = ""/);
  assert.match(src, /gap < 1 Or gap > 2/);
  assert.match(src, /pos = InStr\(pos \+ 1, known, Mid\$\(entered, i, 1\), vbBinaryCompare\)/);
  assert.match(src, /If Len\(preferred\) > 0 Then\s+phones = preferred/);
  assert.match(src, /firstId <> CStr\(records\(i, 3\)\) Or CStr\(records\(i, 4\)\) = "1" Then caution = True/);
  assert.match(src, /keptPrefix & CStr\(records\(i, 1\)\)/);
  assert.match(src, /Join\(parts, " \/ "\)/);
  assert.match(src, /parts\(k\) = saved/);
});

// Minimal in-memory compound document. Include a nonzero source offset to
// exercise the module offset and p-code invalidation in the real patcher.
function workbook() {
  const header = new Uint8Array(512);
  header.set([208,207,17,224,161,177,26,225]);
  header.set([9,0,6,0],30);
  const entry = (name, data, type=2) => {
    const raw = new Uint8Array(128);
    raw.set(Buffer.from(name,'utf16le'));
    raw[64]=name.length*2+2; raw[66]=type;
    return {name, data, raw, type};
  };
  const book = bytes(old + "' LK_STATEMENT_EVENTS_V2 LK_SAVE_EVENTS_V1 LK_FEE_BIND_V1\r\n");
  const module = bytes("' LK_CURRENT_VOYAGE_STATEMENTS_V2 LK_SPECIAL_STATEMENTS_V2 LK_BULK_INDEX_V1 LK_DELIVERY_TAB_COLORS_V1 LK_STATEMENT_DEFAULT_TABS_V1 LK_SAVE_ACCOUNT_V1 LK_FEE_BIND_V1\r\n");
  const dir = Uint8Array.from([25,0,12,0,0,0,...bytes('ThisWorkbook'),49,0,4,0,0,0,3,0,0,0,43,0,0,0,0,0]);
  const entries = [
    entry('Root Entry',null,5), entry('dir',compressVba(dir)),
    entry('ThisWorkbook',Uint8Array.from([1,2,3,...compressVba(book)])),
    entry('Module1',compressVba(module)), entry('_VBA_PROJECT',bytes('cache')),
    entry('__SRP_0',bytes('compiled')),entry('Sheet1',compressVba(bytes('Option Explicit\r\n')))
  ];
  return { 'xl/vbaProject.bin': writeCompound({size:512,header,entries}) };
}
test('full project round trip keeps unrelated modules byte-identical and second pass makes no changes', () => {
  const files=workbook();
  const entries=()=>Object.fromEntries(readCompound(files['xl/vbaProject.bin']).entries.map(e=>[e.name,e.data]));
  const before=entries();
  const status=upgradeStatementMacros(files);
  assert.equal(status.changed,true);
  assert.equal(status.modules,1);
  assert.equal(status.save_refresh_optimized,true);
  const after=entries();
  assert.equal(decompressVba(after.dir)[24],0);
  assert.match(asSource(decompressVba(after.ThisWorkbook)),/LK_CUSTOMER_SUGGESTIONS_V1/);
  assert.deepEqual(after.Module1,before.Module1);
  assert.deepEqual(after.Sheet1,before.Sheet1);
  assert.equal(after.__SRP_0.length,0);
  assert.deepEqual([...after._VBA_PROJECT],[0xcc,0x61,0xff,0xff,0,3,0]);
  const once=files['xl/vbaProject.bin'].slice();
  assert.equal(upgradeStatementMacros(files).changed,false);
  assert.deepEqual(files['xl/vbaProject.bin'],once);
});

test('a single summary only for multi-row B:M block pastes with actual recommendations', () => {
  assert.equal(src.match(/MsgBox/g).length,1);
  assert.match(src, /target.Areas.Count = 1 And changed.Rows.Count > 1 And target.Column <= 2 And target.Column \+ target.Columns.Count - 1 >= 13/);
  assert.match(src, /If bulkPaste And candidateRows > 0 And Application.Interactive And Application.DisplayAlerts Then\s+Application.EnableEvents = oldEvents\s+MsgBox/);
  assert.match(src, /If n >= 8 Then Exit Sub/);
  assert.match(src, /If nameAdded Or phoneAdded Then candidateRows = candidateRows \+ 1/);
  assert.match(src, /If nameAdded Then LKCSAddress sample, listed, "E" & CStr\(r\)/);
  assert.match(src, /If phoneAdded Then LKCSAddress sample, listed, "F" & CStr\(r\)/);
  assert.match(src, /phoneCell.NumberFormat = "General" And Not phoneCell.HasFormula Then phoneCell.NumberFormat = "@"/);
  assert.match(src, /ElseIf pastedPhones.NumberFormat = "General" And Not pastedPhones.HasFormula Then/);
  assert.doesNotMatch(src, /\.Select\b|CircleInvalid|\.Activate\b|AddComment|AddNote/);
});

test('upgrades an already-generated V1 workbook once and reattaches only the review fill after pasting', () => {
  const v1 = bytes(old + "' LK_CUSTOMER_SUGGESTIONS_V1\r\n" +
    'Private Sub LKCSRow()\r\n    phoneAdded = LKCSList(ws.Cells(r, 6), phones, why, caution)\r\nEnd Sub\r\n' +
    'Private Sub LKCustomerSuggestions()\r\n    Set registry = Me.Worksheets("x")\r\nEnd Sub\r\n');
  const upgraded=bindCustomerSuggestions(v1);
  const source=asSource(upgraded);
  assert.equal((source.match(/Sub Workbook_SheetChange/g)||[]).length,1);
  assert.equal((source.match(/LK_RECEIPT_REVIEW_V1/g)||[]).length,1);
  assert.match(source,/rule\.Formula1, "LKBoxReview"/);
  assert.match(source,/rule\.ModifyAppliesToRange area/);
  assert.equal(bindCustomerSuggestions(upgraded), null);
});
