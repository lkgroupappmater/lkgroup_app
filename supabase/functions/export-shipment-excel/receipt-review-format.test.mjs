import test from 'node:test';
import assert from 'node:assert/strict';
import {applyReceiptReviewFormatting} from './receipt-review-format.mjs';

const enc = new TextEncoder(), dec = new TextDecoder();
const sheetPath = (_, name) => ({'물품 입고 내역':'cargo','하역 Zone':'zone'}[name]);
const value = (ref,text) => `<c r="${ref}" t="inlineStr"><is><t>${text}</t></is></c>`;
const heading = r => `<row r="${r}">${value('A'+r,'No')}${value('B'+r,'Zone')}${value('D'+r,'No')}${value('E'+r,'Zone')}</row>`;
const src = {
  'xl/workbook.xml':'<workbook><sheets/><definedNames><definedName name="LKBoxReviewBoxes" localSheetId="0">1</definedName></definedNames><calcPr/></workbook>',
  'xl/styles.xml':'<styleSheet><cellXfs count="1"><xf/></cellXfs><dxfs count="1"><dxf/></dxfs><tableStyles/></styleSheet>',
  cargo:'<worksheet><sheetData><row r="6"><c r="B6"><v>10</v></c></row></sheetData><mergeCells/><conditionalFormatting sqref="B6"><cfRule type="expression" dxfId="0" priority="1"><formula>TRUE</formula></cfRule></conditionalFormatting><dataValidations count="1"><dataValidation type="list" sqref="E6"/></dataValidations><pageMargins/></worksheet>',
  zone:`<worksheet><sheetData>${heading(1)}<row r="2"><c r="A2"><f>\u0027물품 입고 내역\u0027!$B6</f><v>10</v></c></row>${heading(3)}<row r="4"><c r="D4"><v>20</v></c></row></sheetData><phoneticPr/><pageMargins/></worksheet>`,
};
const filesFrom = input => Object.fromEntries(Object.entries(input).map(([name,xml])=>[name,enc.encode(xml)]));

test('preserves original rules, uses actual box pairs, and never fills headings or gaps', () => {
  const files = filesFrom(src);
  applyReceiptReviewFormatting(files,{sheetPath},{cargoLast:20});
  const xml = name => dec.decode(files[name]);
  assert.match(xml('zone'), /sqref="A2:B2 A4:B4"/);
  assert.match(xml('zone'), /sqref="D2:E2 D4:E4"/);
  assert.match(xml('zone'), /VLOOKUP\(\$D2,LKBoxReviewBoxes_2,65,FALSE\)/);
  assert.match(xml('zone'), /<phoneticPr\/><conditionalFormatting[^]*<\/conditionalFormatting><pageMargins\/>/);
  assert.match(xml('xl/workbook.xml'), /name="LKBoxReviewBoxes_2"[^>]*>'물품 입고 내역'!\$B\$6:\$BN\$20</);
  assert.match(xml('xl/styles.xml'), /<dxfs count="6"><dxf\/>/);
  assert.match(xml('cargo'), /sqref="A6:BM20"/);
  assert.match(xml('cargo'), /dxfId="0" priority="6"><formula>TRUE</);
  assert.match(xml('cargo'), /<dataValidations count="2"><dataValidation type="list" sqref="E6"\/>/);
  assert.match(xml('cargo'), /sqref="BM6:BM20"><formula1>"자동,표시 없음,노랑,주황,초록,파랑,보라"</);
  const once = {...files};
  applyReceiptReviewFormatting(files,{sheetPath},{cargoLast:20});
  assert.deepEqual(files,once);
  applyReceiptReviewFormatting(files,{sheetPath},{cargoLast:40});
  assert.doesNotMatch(xml('cargo')+xml('xl/workbook.xml'), /BM20|\$BN\$20/);
});

test('cargo sheets without a zone retain the intake selector and rows', () => {
  const files = filesFrom(src); delete files.zone;
  applyReceiptReviewFormatting(files,{sheetPath},{cargoLast:30});
  assert.match(dec.decode(files.cargo), /sqref="A6:BM30"/);
  assert.equal(dec.decode(files['xl/workbook.xml']), src['xl/workbook.xml']);
});
