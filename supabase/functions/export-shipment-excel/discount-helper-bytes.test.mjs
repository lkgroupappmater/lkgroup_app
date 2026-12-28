import test from 'node:test';
import assert from 'node:assert/strict';
import {renderDiscountHelper} from './discount-helper-bytes.mjs';
import {validateDiscountWorksheet} from './discount-workbook.mjs';

const token='__ROW__';
function cell(col){
  const ref=col+token, string='ABCDJKLMNS'.includes(col), selector='OPQR'.includes(col);
  return '<c r="'+ref+'"'+(string?' t="str"':'')+'><f'+(selector?' t="array" ref="'+ref+'"':'')+
     '>'+('테스트'+token+'+').repeat(7)+'1</f><v>'+(string?'':'0')+'</v></c>';
}
const source='ABCDEFGH'.split('').map(cell).join('');
const cargo='JKLMNOPQRS'.split('').map(cell).join('');
const enc=new TextEncoder(), dec=new TextDecoder();
function reference(last){
 const end=Math.max(last,256),head='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="A1:S'+end+'"/><sheetData>';
 let xml=head;for(let r=1;r<=end;r++){
  xml+='<row r="'+r+'">'+(r>=3&&r<=256?source:'').replaceAll(token,String(r))+(r>=6&&r<=last?cargo:'').replaceAll(token,String(r))+'</row>';
 }
 return xml+'</sheetData></worksheet>';
}
test('generated worksheet and actual formula/cache checks match over every row-width and template boundary',()=>{
 for(const last of [0,5,6,10,255,256,257,1010]){
  const xml=reference(last);let largest=0;
  const result=renderDiscountHelper(Math.max(256,last),last,source,cargo,token,bytes=>{
   largest=Math.max(largest,bytes.length);return validateDiscountWorksheet(bytes);
  });
  assert.deepEqual(result.data,enc.encode(xml));
  assert.deepEqual(result.validation,validateDiscountWorksheet(xml));
  assert.ok(largest<150000);
 }
});
test('a corruption inside later output bytes fails the same validation',()=>{
 const last=500,xml=reference(last);
 const corruptions=[
  ['<f t="array" ref="O400">','<f t="array" ref="O399">'],
  ['<c r="J400" t="str">','<c r="J400">'],
  ['<c r="A200" t="str"><f>','<c r="A200" t="str"><f t="shared" si="1">'],
  ['<c r="S300" t="str"><f>','<c r="S300" t="str"><f/>'],
 ];
 for(const [before,after] of corruptions){
  assert.ok(xml.includes(before));
  let error;
  try{validateDiscountWorksheet(xml.replace(before,after));}catch(e){error=e;}
  assert.ok(error);
  assert.throws(()=>renderDiscountHelper(last,last,source,cargo,token,bytes=>validateDiscountWorksheet(dec.decode(bytes).replace(before,after))),{message:error.message});
 }
});
test('a complete missing selector is detected even when all surviving cells validate',()=>{
 const incomplete=cargo.replace(cell('Q'),'');
 assert.throws(()=>renderDiscountHelper(256,6,source,incomplete,token,validateDiscountWorksheet),/Invalid generated discount formula counts/);
});
