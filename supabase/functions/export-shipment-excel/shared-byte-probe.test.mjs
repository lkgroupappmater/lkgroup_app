import assert from 'node:assert/strict';
import test from 'node:test';
import {normalizeExcelSharedFormulas} from './excel-shared-compatibility.mjs';

const bytes=s=>new TextEncoder().encode(s);
const data=body=>({'xl/worksheets/test.xml':bytes('<worksheet><sheetData><row r="1">'+body+'</row></sheetData></worksheet>')});
test('shared master detection via UTF-8 bytes has identical repairs and failures',()=>{
 const cases=[
  '<c r="A1"><f>1</f><v>1</v></c>',
  '<c r="A1"><f t="array" ref="A1">1</f><v>1</v></c>',
  '<c r="A1"><f t="shared" si="1" ref="A1:B1">Source!B1</f></c><c r="B1"><f t="shared" si="1"/></c>',
  '<c r="A1"><f t="shared" si="3" ref="A1:B1">1+1</f></c><c r="B1"><f t="shared" si="3"/></c>',
 ];
 for(const formula of cases){
   const classic=data(formula),bounded=data(formula);
   assert.deepEqual(normalizeExcelSharedFormulas(classic),normalizeExcelSharedFormulas(bounded,{scanBytes:true}));
   assert.deepEqual(classic,bounded);
 }
 for(const scanBytes of [true,false]){
   assert.throws(()=>normalizeExcelSharedFormulas(data('<c r="B1"><f t="shared" si="1" ref="A1:B1">Source!B1</f></c>'),{scanBytes}),/Invalid Excel shared formula master/);
 }
});
