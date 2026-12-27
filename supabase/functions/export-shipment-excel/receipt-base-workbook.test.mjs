import assert from 'node:assert/strict';
import test from 'node:test';
import {prepareReceiptBaseWorkbook} from './receipt-base-workbook.mjs';
import {seaFontProfile} from './sea-font-profile.mjs';

const bytes=s=>new TextEncoder().encode(s);
const text=b=>new TextDecoder().decode(b);
function example(){
 const sheets=['Row data','명세서 빠르게 확인','LKS 01','LKS XX'];
 const [badFont,badAlign]=seaFontProfile.styles[0][0];
 const plain='<worksheet><sheetData/></worksheet>';
 const files={
  'xl/workbook.xml':bytes('<workbook><sheets>'+sheets.map((n,i)=>'<sheet name="'+n+'" sheetId="'+(i+1)+'" r:id="r'+i+'"/>').join('')+'</sheets></workbook>'),
  'xl/_rels/workbook.xml.rels':bytes('<Relationships>'+sheets.map((_,i)=>'<Relationship Id="r'+i+'" Target="worksheets/sheet'+i+'.xml"/>').join('')+'</Relationships>'),
  'xl/styles.xml':bytes('<styleSheet><fonts count="1">'+badFont+'</fonts><cellXfs count="1"><xf fontId="0" numFmtId="3" borderId="2">'+badAlign+'</xf></cellXfs></styleSheet>'),
 };
 for(const [i] of sheets.entries())files['xl/worksheets/sheet'+i+'.xml']=bytes(i?plain:'<worksheet><sheetData><row r="1"><c r="AK1" s="0"><f>2+3</f><v>5</v></c></row></sheetData></worksheet>');
 return files;
}
test('only the known SEA BASE template acquires its source font without changing the formula, number formatting or cached value',()=>{
 const files=example(),meta={route:'kr_la_sea',voyage:'V00'};
 const result=prepareReceiptBaseWorkbook(files,meta);
 assert.equal(result.receipt_paste,'absent');assert.equal(result.presentation.cells,1);
 assert.match(text(files['xl/worksheets/sheet0.xml']),/<c r="AK1" s="1"><f>2\+3<\/f><v>5<\/v>/);
 assert.match(text(files['xl/styles.xml']),/<sz val="11"\/>/);
 assert.match(text(files['xl/styles.xml']),/<xf fontId="1" numFmtId="3" borderId="2"/);
 const before={...files};assert.equal(prepareReceiptBaseWorkbook(files,meta).presentation.changed,false);
 for(const k of Object.keys(before))assert.strictEqual(files[k],before[k]);
});
test('historical voyages, other routes, and signed packages preserve their stored parts',()=>{
 for(const meta of [{route:'kh_la_land',voyage:'V00'},{route:'kr_la_sea',voyage:'V01'},{route:'kr_la_air',voyage:'V38'}]){
  const files=example(),before={...files};assert.equal(prepareReceiptBaseWorkbook(files,meta),null);
  for(const k of Object.keys(before))assert.strictEqual(files[k],before[k]);
 }
 const air=example();const original=air['xl/styles.xml'];
 const a=prepareReceiptBaseWorkbook(air,{route:'kr_la_air',voyage:'V00'});assert.equal(a.receipt_paste,'absent');assert(!('presentation' in a));assert.strictEqual(air['xl/styles.xml'],original);
 const signed=example();signed['_xmlsignatures/sig1.xml']=bytes('signature');
 const s=prepareReceiptBaseWorkbook(signed,{route:'kr_la_sea',voyage:'V00'});assert.equal(s.receipt_paste,'signed-workbook');
});

// To exercise a real, privately held V2 project, point the matching variable
// at its extracted xl/vbaProject.bin and run node --test on this file. The test
// operates in memory and never logs module source or workbook contents.
for(const [route,file] of [['kr_la_sea',process.env.LK_TEST_RECEIPT_SEA_V2],['kr_la_air',process.env.LK_TEST_RECEIPT_AIR_V2]]){
 test('upgrade and preserve the native receipt entry points for '+route,{skip:!file},async()=>{
  const {readFileSync}=await import('node:fs');
  const api=await import('./statement-macros.mjs');
  const {upgradeReceiptPasteProject}=await import('./receipt-paste-v3.mjs');
  const options={preserveInvoiceBodyStyles:route==='kr_la_sea'};
  const result=upgradeReceiptPasteProject(new Uint8Array(readFileSync(file)),api,options);
  assert.equal(result.state,'upgraded-v2-to-v3');
  const entries=api.readCompound(result.project).entries;
  const source=name=>Buffer.from(api.decompressVba(entries.find(e=>e.name===name).data)).toString('latin1');
  const book=source('ThisWorkbook'),standard=source('Module1');
  assert.match(book,/Private Sub Workbook_SheetChange[^\r\n]*\r\n\s*If LKCSQueuePaste\(Sh, Target\) Then Exit Sub/);
  assert.match(book,/Application\.OnTime EarliestTime:=mLKTimer, Procedure:=mLKProcedure/);
  assert.match(book,/Private Sub Workbook_BeforeClose\(Cancel As Boolean\)/);
  assert.match(standard,/Public Sub LKCSReceiptTimerTick\(\)/);
  assert.equal(standard.includes("' LK_FIT_KEEP_STYLES_V1"),options.preserveInvoiceBodyStyles);
  assert.equal(upgradeReceiptPasteProject(result.project,api,options).state,'already-v3');
  const registered={'xl/vbaProject.bin':result.project};
  assert.equal(api.upgradeStatementMacros(registered).changed,false);
  assert.strictEqual(registered['xl/vbaProject.bin'],result.project);
 });
}
