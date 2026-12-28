import test from 'node:test';
import assert from 'node:assert/strict';
import {withCanonicalRecipientRegistry} from './canonical-recipient-registry.mjs';

function worksheet() {
  const columnTags = Array.from({length:14},(_,i)=>'<col min="'+(i+1)+'" max="'+(i+1)+'" width="12"/>').join('');
  const cell = (col,r,text) => '<c r="'+col+r+'" s="1" t="inlineStr"><is><t>'+text+'</t></is></c>';
  function row(r,contents='') { return '<row r="'+r+'">'+contents+'</row>'; }
  return '<worksheet><dimension ref="A1:N8"/><sheetViews><sheetView><pane topLeftCell="A6"/></sheetView></sheetViews><cols>'+columnTags+'</cols><sheetData>'+
    Array.from({length:5},(_,i)=>row(i+1,cell('B',i+1,'original'))).join('')+
    row(6,cell('B',6,'A historic order')+'<c r="I6"><v>41</v></c>'+cell('M',6,'individual')+'<c r="N6"><f>1+1</f><v>2</v></c>')+
    row(7,cell('B',7,'B historic order')+'<c r="I7"><v>42</v></c>'+cell('M',7,'another contact'))+
    row(8,cell('B',8,'merged alias'))+'</sheetData><autoFilter ref="A5:E8"/><mergeCells count="4">'+
    [1,2,3,4].map(r=>'<mergeCell ref="B'+r+':E'+r+'"/>').join('')+'</mergeCells></worksheet>';
}

const records = [
  {customer_no:42,name:'Account A (payer 2)',phone:'demo 201'},
  {customer_no:41,name:'A & B',phone:'demo 101 / demo 102\rtest'},
  {customer_no:43,name:'Old account',phone:'demo 301',active:false},
  {customer_no:44,name:'Prior duplicate',phone:'demo 302',merged_into:'account-A'}
];

test('uses one visible row per current ID, preserves separate payers and hidden history',()=>{
 const source=worksheet(),result=withCanonicalRecipientRegistry(source,records);
 assert.equal((result.match(/ hidden="1"/g)||[]).length,14);
 assert.equal((result.match(/<c r="O\d+"[^>]*><v>/g)||[]).length,2);
 assert.match(result,/<c r="O6" s="1"><v>41<\/v>/);
 assert.match(result,/A &amp; B/);assert.match(result,/demo 101 \/ demo 102&#13;test/);
 assert.match(result,/<c r="O7" s="1"><v>42<\/v>/);assert.match(result,/Account A \(payer 2\)/);
 assert.ok(result.includes('A historic order') && result.includes('B historic order') && result.includes('merged alias'));
 assert.ok(!result.includes('Old account') && !result.includes('Prior duplicate'));
 assert.match(result,/<autoFilter ref="O5:Q7"/);assert.match(result,/topLeftCell="O6"/);
 assert.match(result,/<mergeCell ref="O4:Q4"/);assert.match(result,/r="N6"><f>1\+1<\/f><v>2<\/v>/);
 assert.equal(withCanonicalRecipientRegistry(result,records),result);
});

test('passive workbook suggestions display full registered phone, repeatable after a merge and edits',()=>{
 const result=withCanonicalRecipientRegistry(worksheet(),records,{passive:true});
 assert.match(result,/<c r="M6" s="1" t="inlineStr"><is><t xml:space="preserve">demo 101 \/ demo 102&#13;test<\/t>/);
 assert.equal(withCanonicalRecipientRegistry(result,records,{passive:true}),result);
 const current=withCanonicalRecipientRegistry(worksheet(),[{customer_no:42,name:'Renamed',phone:'new registered'}],{passive:true});
 assert.match(current,/<c r="O6" s="1"><v>42<\/v>/);
 assert.ok(!current.includes('payer 2')&&!current.includes('demo 101'));
 assert.match(current,/<c r="M7" s="1" t="inlineStr"><is><t xml:space="preserve">new registered/);
 assert.equal((current.match(/<c r="O\d+"[^>]*><v>/g)||[]).length,1);
});

test('rejects missing, invalid, or duplicate current registry inputs',()=>{
 assert.throws(()=>withCanonicalRecipientRegistry(worksheet(),null),/Missing/);
 assert.throws(()=>withCanonicalRecipientRegistry(worksheet(),[{customer_no:0}]),/Invalid/);
 assert.throws(()=>withCanonicalRecipientRegistry(worksheet(),[records[0],records[0]]),/duplicate/);
 assert.throws(()=>withCanonicalRecipientRegistry(worksheet().replace('A1:N8','A1:Z8'),records),/layout/);
});
