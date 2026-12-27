import test from 'node:test';
import assert from 'node:assert/strict';
import {
  applyCustomerIdWorkbook, cellValue, makeIdentityTables, nameKey, phoneKey, sheetPath,
} from '../functions/export-shipment-excel/customer-id-workbook.mjs';

const encode = s => new TextEncoder().encode(s);
const decode = data => new TextDecoder().decode(data);
function fixture() {
  return {
    '[Content_Types].xml': encode('<Types></Types>'),
    'xl/workbook.xml': encode('<workbook><sheets><sheet name="고객 리스트" sheetId="1" r:id="rId1"/><sheet name="물품 입고 내역" sheetId="2" r:id="rId2"/></sheets></workbook>'),
    'xl/_rels/workbook.xml.rels': encode('<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>'),
    'xl/worksheets/sheet1.xml': encode('<worksheet><sheetData><row r="3"><c r="A3" s="21"/></row><row r="4"><c r="B4" s="42"/></row></sheetData></worksheet>'),
    'xl/worksheets/sheet2.xml': encode('<worksheet><sheetData><row r="6"><c r="F6" s="55"/><c r="N6"/></row><row r="7"><c r="N7"/></row></sheetData></worksheet>'),
  };
}
function customer(no, name, phone, extra = {}) {
  return {id: `synthetic-${no}`, customer_no:no, name, phone, name_key:nameKey(name), phone_key:phoneKey(phone), ...extra};
}
function render(context, files = fixture()) {
  const {tables} = applyCustomerIdWorkbook(files, context);
  const xml = decode(files[sheetPath(files, '고객 ID')]);
  const cells = new Map([...xml.matchAll(/<c r="([A-Z]+\d+)"[^>]*>[\s\S]*?<\/c>/g)].map(m => [m[1], m[0]]));
  const read = ref => cellValue(cells.get(ref) ?? '', []);
  const lookup = [];
  for (let i = 6; cells.has('G' + i); ++i) lookup.push([...('GHIJ')].map(c => read(c + i)));
  return {xml, tables, lookup, cells, read, files};
}

test('hidden lookup can outgrow A:E without altering exact ID rows, styles, filter, or cargo formulas', () => {
  const context = {customers: [customer(31, '모의 & 가', '02000000001 / 020-0000-0002,02000000003;02000000004|02000000005\n02000000006 / +856 20 0000 0001')]};
  const {tables, xml, lookup, cells, files, read} = render(context);
  assert.deepEqual(tables.ids, makeIdentityTables(context).ids);
  assert.equal(tables.ids.length, 6);
  for (let i = 0; i < tables.ids.length; i++) {
    tables.ids[i].forEach((v, j) => {
      const ref = 'ABCDE'[j + (i < 4 ? 1 : 0)] + (i + 1);
      assert.equal(read(ref), String(v));
      assert.ok(cells.get(ref).includes(i < 5 ? 's="21"' : 's="42"'));
    });
  }
  assert.match(xml, /<dimension ref="A1:N11"\/>/);
  assert.match(xml, /<autoFilter ref="A5:E6"\/>/);
  for (let i = 1; i <= 4; i++) assert.ok(xml.includes(`<mergeCell ref="B${i}:E${i}"/>`));
  const cols = [...xml.matchAll(/<col min="(\d+)"[^>]*\/>/g)];
  assert.deepEqual(cols.filter(m => m[0].includes('hidden="1"')).map(m => Number(m[1])), [1, 6, 7, 8, 9, 10, 11, 12, 13, 14]);
  assert.deepEqual(cols.slice(0, 5).map(m => +m[0].match(/width="(\d+)"/)[1]), [48, 32, 28, 15, 18]);
  assert.equal(cells.has('F6'), false);
  assert.equal(cells.has('A7'), false);
  assert.match(cells.get('H6'), /t="inlineStr"/);
  assert.match(cells.get('J6'), /t="inlineStr"/);
  assert.deepEqual(lookup, ['02000000001','020-0000-0002','02000000003','02000000004','02000000005','02000000006'].map(p => ['모의 & 가',p,'31','0']));
  const cargo = decode(files[sheetPath(files, '물품 입고 내역')]);
  assert.match(cargo, /고객 ID&apos;!\$A\$6:\$E\$6,4,FALSE/);
  assert.match(cargo, /<c r="F6" s="55"\/>/);
});

test('SQL protection and shared normalized phones protect all contacts for each affected ID', () => {
  const context = {customers: [
    customer(21, '모의가', '020-0000-0001 / 020-0000-0002'),
    customer(22, '모의나', '+856 20 0000 0002'),
    customer(23, '모의다', '0082 10 0000 0003', {protected:true}),
    customer(24, '모의라', '010-0000-0004 / +82 10 0000 0004'),
    customer(25, '모의마', '020-0000-0005'),
    customer(26, '모의바', '020-0000-0005'),
  ]};
  assert.deepEqual(render(context).lookup, [
    ['모의가','020-0000-0001','21','1'], ['모의가','020-0000-0002','21','1'],
    ['모의나','+856 20 0000 0002','22','1'], ['모의다','0082 10 0000 0003','23','1'],
    ['모의라','010-0000-0004','24','0'], ['모의마','020-0000-0005','25','1'],
    ['모의바','020-0000-0005','26','1'],
  ]);
});

test('lookup drops ambiguous inputs and never suggests aliases or historic source data', () => {
  const context = {
    customers: [
      ...['', '###', '수취인 불명', '수취인 불명 / 모의가', '비엔티엔 픽업 / 모의가', '시내 픽업／ 모의나', '운임 따로 지불 / 모의다', 'unknown', '미상', '불명', '미확인', 'XX', '123'].map((name, i) => customer(i+41, name, '02000000001')),
      customer(60, '모의가', '020-0***-0001/010-000-0001/020-0000-000/xx12345678/1234567/00000000/02000000001'),
      customer(61, '모의나', '02000000001', {merged_into:'synthetic-60'}),
      customer(62, '모의다', '02000000001', {active:false}),
      customer(63, '모의라', null), customer(0, '모의마', '02000000001'),
    ],
    aliases: [{customer_registry_id:'synthetic-60',name_key:'대체이름',phone_key:'02000000009'}],
    sources: [{customer_no:60,source_name:'예전이름',source_phone:'02000000008'}],
  };
  const {tables,lookup} = render(context);
  assert.ok(tables.ids.some(row => row[1] === '대체이름'));
  assert.ok(tables.ids.some(row => row[1] === '예전이름'));
  assert.deepEqual(lookup, [['모의가','02000000001','60','0']]);
});

test('re-export replaces the lookup including stale contacts when the registry is empty', () => {
  const {files} = render({customers:[customer(91, '모의가', '02000000001/02000000002')]});
  const {xml,lookup} = render({customers:[]}, files);
  assert.deepEqual(lookup, []);
  assert.doesNotMatch(xml, /0200000000[12]|<c r="G6"/);
  assert.match(xml, /<autoFilter ref="A5:E6"\/>/);
});

test('XLSX lists and fallback columns use bounded ranges and no formula in E, F or Q', () => {
  const ctx = {customers:[customer(71,'가상 고객','01000000123')]};
  const {files} = render(ctx);
  const source = () => decode(files[sheetPath(files,'물품 입고 내역')]);
  const review = () => decode(files[sheetPath(files,'신규 고객 ID')]);
  assert.match(source(), /sqref="E6:E7"/);
  assert.match(source(), /sqref="F6:F7"/);
  assert.match(source(), /INDEX\(LKCSPhones,ROW\(\)-5\)/);
  assert.doesNotMatch(source(), /<c r="[EFQ]6"[^>]*><f>/);
  assert.match(review(), /추천 이름/);
  assert.match(review(), /추천 연락처/);
  assert.match(review(), /지불처·동명이인 확인/);
  assert.match(review(), /\$L\$6:\$L\$6/);
  assert.doesNotMatch(review(), /INDIRECT\(|OFFSET\(|\$[A-Z]+:\$[A-Z]+/);
  render(ctx,files);
  assert.equal((source().match(/<dataValidation /g) || []).length, 2);
});

test('XLSM retains its macro dropdowns and adds normalized contact keys for offline review fills', () => {
  const f = fixture();
  f['xl/vbaProject.bin'] = encode('synthetic');
  const {files,xml} = render({customers:[customer(83,'모의 고객','02000000888')]}, f);
  assert.match(xml,/A1:N6/);
  assert.doesNotMatch(decode(files[sheetPath(files,'신규 고객 ID')]), /추천 연락처|LKCSPhones/);
  assert.doesNotMatch(decode(files[sheetPath(files,'물품 입고 내역')]), /<dataValidation /);
  assert.equal(decode(files['xl/vbaProject.bin']),'synthetic');
});

test('individual statement templates use the original L2 and L4 cells', () => {
  const f=fixture();
  f['xl/worksheets/sheet2.xml']=encode('<worksheet><sheetData><row r="1"><c r="L1" t="inlineStr"><is><t>번호</t></is></c><c r="M1"/></row><row r="2"><c r="I2" t="inlineStr"><is><t>고객</t></is></c><c r="L2"/></row><row r="4"><c r="L4"/></row></sheetData></worksheet>');
  const {files}=render({customers:[customer(99,'모의 B','02000000123')]},f);
  const sheet=decode(files['xl/worksheets/sheet2.xml']);
  assert.match(sheet,/sqref="L2"/);
  assert.match(sheet,/sqref="L4"/);
  assert.match(sheet,/INDEX\(LKCSPhones,1\)/);
});

test('receipt color and reviewed decision remain tied to the matching box across a split and re-export', () => {
  const f=fixture();
  f['xl/worksheets/sheet2.xml']=encode('<worksheet><cols><col min="65" max="72" hidden="1"/></cols><sheetData>'+
    '<row r="5"><c r="Q5" s="7"/></row>'+
    '<row r="6"><c r="B6" t="inlineStr"><is><t>S17(02)</t></is></c><c r="E6" t="inlineStr"><is><t>Kim</t></is></c><c r="F6" t="inlineStr"><is><t>01234567</t></is></c><c r="N6"/></row>'+
    '<row r="7"><c r="B7" t="inlineStr"><is><t>S17(03)</t></is></c><c r="N7"/></row></sheetData></worksheet>');
  f['xl/worksheets/sheet1.xml']=encode('<worksheet><sheetData><row r="4"><c r="A4" t="inlineStr"><is><t>LKS 01</t></is></c></row></sheetData></worksheet>');
  const ctx={customers:[]};
  const read=()=>decode(f['xl/worksheets/sheet2.xml']);
  const ship={box_number:'s17(02)',receipt_review_override:'파랑',receipt_review_color:'파랑',receipt_review_suggested:false};
  applyCustomerIdWorkbook(f,ctx,{shipments:[ship]});
  assert.match(read(),/<c r="BM5" s="7"[^>]*>.*?확인 표시색/);
  assert.match(read(),/<col min="65" max="65" width="16" customWidth="1"/);
  assert.match(read(),/<c r="BP6"[^>]*><is><t[^>]*>N3\|Kim\|01234567<\/t>/);
  assert.match(read(),/<c r="BN6"[^>]*><f [^>]*ref="BN6:BN7">[^<]+<\/f><v>파랑<\/v>/);
  assert.doesNotMatch(read(),/<c r="BM7"/);
  applyCustomerIdWorkbook(f,ctx,{shipments:[{...ship,box_number:'S17(03)',receipt_review_suggested:true}]});
  assert.match(read(),/<c r="BM7"[^>]*><is><t[^>]*>파랑<\/t>/);
  assert.match(read(),/<c r="BM6"[^>]*><is><t[^>]*><\/t>/);
  assert.doesNotMatch(read(),/N3\|Kim\|01234567/);
});
