import assert from 'node:assert/strict';
import test from 'node:test';
import {rewriteWorksheetHeaderRows} from './worksheet-header-rows.mjs';
import {rewriteWorksheetRows} from './worksheet-rows.mjs';
const enc = new TextEncoder();
const row = (n,text)=>'<row r="'+n+'"><c r="A'+n+'" t="inlineStr"><is><t>'+text+'</t></is></c></row>';
const sheet = content=>enc.encode('<worksheet><sheetData>'+content+'</sheetData></worksheet>');
test('verified SEA header repair preserves identical bytes and handles UTF-8 offsets on change',()=>{
 const src=sheet(row(1,'한글 😀').repeat(1)+row(2,'ລາວ'.repeat(7000))+row(3,'세 번째')+row(4,'four')+row(5,'tail'.repeat(80000)));
 assert.strictEqual(rewriteWorksheetHeaderRows(src,4,r=>r),src);
 const change=(r,n)=>Number(n)<=4?r.replace('한글','English') : r;
 assert.deepEqual(rewriteWorksheetHeaderRows(src,4,change),rewriteWorksheetRows(src,change));
});
test('unsupported headers fall back without executing edits twice',()=>{
 const fail=()=>{throw Error('unexpected callback')};
 for(const raw of [
    sheet(row(1,'first')+row(3,'missing')), sheet('<row r="1"/>'+row(2,'next')),
    sheet(row(1,'x'.repeat(300000))+row(2,'end')),Uint8Array.of(0xef,0xbb,0xbf,60,1),
 ])assert.strictEqual(rewriteWorksheetHeaderRows(raw,2,fail),null);
});
