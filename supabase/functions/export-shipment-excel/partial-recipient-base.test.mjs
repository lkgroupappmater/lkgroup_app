import assert from 'node:assert/strict';
import test from 'node:test';
import {readFileSync} from 'node:fs';
import {prepareReceiptBaseWorkbook} from './receipt-base-workbook.mjs';
import * as compound from './statement-macros.mjs';
import {upgradeUnifiedRecipientProject} from './unified-recipient-v5.mjs';
import {upgradePartialRecipientProject} from './partial-recipient-v4.mjs';

test('partial-recipient maintenance is scoped to the two receipt BASEs and preserves signed projects',()=>{
 const untouched={'xl/vbaProject.bin':Uint8Array.of(1)};
 for(const metadata of [{route:'kr_la_sea',voyage:'V01'},{route:'kr_la_air',voyage:'V09'},{route:'th_la_land',voyage:'V00'}]){
  const file=untouched['xl/vbaProject.bin'];
  assert.strictEqual(prepareReceiptBaseWorkbook(untouched,metadata),null);
  assert.strictEqual(untouched['xl/vbaProject.bin'],file);
 }
 const signed={...untouched,'xl/vbaProjectSignature.bin':Uint8Array.of(2)};
 const report=prepareReceiptBaseWorkbook(signed,{route:'kr_la_air',voyage:'V00'});
 assert.equal(report.partial_recipient,'signed-project');
 assert.strictEqual(signed['xl/vbaProject.bin'],untouched['xl/vbaProject.bin']);
 const missing={};
 assert.equal(prepareReceiptBaseWorkbook(missing,{route:'kr_la_air',voyage:'V00'}).partial_recipient,'absent');
 assert.deepEqual(missing,{});
});

// These optional inputs are private extracts of xl/vbaProject.bin from the V3
// BASE. They remain local to the operator. Only the VBA project is provided.
for(const [route,file] of [['kr_la_sea',process.env.LK_TEST_PARTIAL_SEA_V3],['kr_la_air',process.env.LK_TEST_PARTIAL_AIR_V3]]){
 test('partial choices retain the existing deferred paste code, invoice handling and project shape for '+route,{skip:!file},()=>{
  const initial=new Uint8Array(readFileSync(file));
  const files={'xl/vbaProject.bin':initial},meta={route,voyage:'V00'};
  const before=compound.readCompound(initial);
  const first=prepareReceiptBaseWorkbook(files,meta);
  const project=files['xl/vbaProject.bin'];
  assert.notDeepEqual(project,initial);
  assert.equal(first.receipt_paste,'already-v3');
  const after=compound.readCompound(project);
  assert.deepEqual(after.entries.map(x=>x.name),before.entries.map(x=>x.name));
  const oldStandard=before.entries.find(e=>e.name==='Module1'),standard=after.entries.find(e=>e.name==='Module1');
  assert.deepEqual(standard.data,oldStandard.data);
  const book=Buffer.from(compound.decompressVba(after.entries.find(e=>e.name==='ThisWorkbook').data)).toString('latin1');
  assert(book.includes("' LK_PARTIAL_RECIPIENT_V4"));
  assert(book.includes("' LK_RECEIPT_PASTE_QUEUE_V3"));
  assert(book.includes('_LK_ReceiptChoices_V4'));
  assert.match(book,/Private Sub Workbook_SheetChange[^\r\n]*\r\n[\s\S]{0,250}LKCSQueuePaste\(Sh, Target\)/);
  assert.deepEqual(Object.keys(files),['xl/vbaProject.bin']);
  prepareReceiptBaseWorkbook(files,meta);
  assert.strictEqual(files['xl/vbaProject.bin'],project);
  assert(!compound.upgradeStatementMacros(files).changed);
 });
}

function syntheticProject(lines) {
  const header = Buffer.alloc(512);
  Buffer.from([0xd0,0xcf,0x11,0xe0,0xa1,0xb1,0x1a,0xe1]).copy(header);
  header.writeUInt16LE(0x3e, 24);
  header.writeUInt16LE(3, 26);
  header.writeUInt16LE(0xfffe, 28);
  header.writeUInt16LE(9, 30);
  header.writeUInt16LE(6, 32);
  header.writeUInt32LE(4096, 56);

  function entry(name, type, data) {
    const raw = Buffer.alloc(128);
    const label = Buffer.from(name + '\0', 'utf16le');
    label.copy(raw);
    raw.writeUInt16LE(label.length, 64);
    raw[66] = type;
    raw[67] = 1;
    raw.fill(0xff, 68, 80);
    return {name, type, data, raw, start: 0xfffffffe, size: data?.length ?? 0};
  }
  const source = Buffer.from(lines.join('\r\n') + '\r\n', 'latin1');
  const entries = [
    entry('Root Entry', 5, null),
    entry('ThisWorkbook', 2, compound.compressVba(source)),
    entry('_VBA_PROJECT', 2, Buffer.alloc(7)),
    entry('Module1', 2, compound.compressVba(Buffer.from('Sub Example()\r\nEnd Sub\r\n'))),
  ];
  return compound.writeCompound({header, size: 512, entries});
}

test('a generated project gets one CP949 patch and ambiguous input is left intact', () => {
  const lines = [
    "' LK_RECEIPT_PASTE_QUEUE_V3",
    "Private mLKRows(6 To 1005) As Boolean",
    "    If LKCSQueuePaste(Sh, Target) Then Exit Sub",
    "' LK_STATEMENT_EVENTS_V2",
    "    If IsError(enteredName) Or IsError(enteredPhone) Then GoTo Render",
    '    records = registry.Range("G6:J" & registryLast).Value2',
  ];
  const seed = syntheticProject(lines);
  const upgrade = upgradePartialRecipientProject(seed, compound);
  assert.equal(upgrade.state, 'upgraded-v3-to-v4');
  const read = (p,name) => compound.readCompound(p).entries.find(e => e.name === name).data;
  const code = new TextDecoder('euc-kr').decode(compound.decompressVba(read(upgrade.project,'ThisWorkbook')));
  assert(code.includes('수취인불명'));
  assert(code.includes('_LK_ReceiptChoices_V4'));
  assert(code.includes('If LKPAccept(Sh, Target) Then Exit Sub\r\n    If LKCSQueuePaste(Sh, Target) Then Exit Sub'));
  assert.deepEqual(read(seed, 'Module1'), read(upgrade.project, 'Module1'));
  assert.strictEqual(upgradePartialRecipientProject(upgrade.project, compound).project, upgrade.project);

  const unified = upgradeUnifiedRecipientProject(upgrade.project, compound);
  assert.equal(unified.state, 'upgraded-v4-to-v5');
  assert.equal(upgradeUnifiedRecipientProject(unified.project, compound).state, 'already-v5');
  assert.deepEqual(read(upgrade.project, 'Module1'), read(unified.project, 'Module1'));
  const newCode = new TextDecoder('euc-kr').decode(compound.decompressVba(read(unified.project,'ThisWorkbook')));
  assert.ok(newCode.includes('mLUCanon = registry.Range("O6:Q" & last).Value2'));
  assert.ok(newCode.includes('CStr(mLUCanon(pos, 3))'));
  assert.ok(newCode.includes('지불처 수동 확인'));
  assert.equal(upgradeUnifiedRecipientProject(seed, compound).state, 'unsupported');

  for (const contents of [lines.slice(1), [...lines, lines[2]], lines.slice(0,-1)]) {
    const unsupported = syntheticProject(contents);
    const result = upgradePartialRecipientProject(unsupported, compound);
    assert.equal(result.state, 'unsupported');
    assert.strictEqual(result.project, unsupported);
  }
});
