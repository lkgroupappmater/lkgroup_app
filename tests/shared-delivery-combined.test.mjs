import test from 'node:test';
import assert from 'node:assert/strict';
import {refreshCombinedDeliveryInputs} from '../supabase/functions/export-shipment-excel/customer-id-workbook.mjs';
const encode=v=>new TextEncoder().encode(v),decode=v=>new TextDecoder().decode(v);
const line=(n,values)=>'<row r="'+n+'">'+values.map((v,i)=>'<c r="'+String.fromCharCode(65+i)+n+'" s="1" t="inlineStr"><is><t>'+v+'</t></is></c>').join('')+'</row>';
test('Thai-style combined input refreshes original carrier and address and adds shared profiles without moving any existing row',()=>{
 const old=line(3,['40','Original','','OLD','Old','']);
 const title=line(1,['Local delivery']),head=line(2,['No','Name','Tel','Delivery Company','Address','Notes']);
 const files={'xl/workbook.xml':encode('<workbook><sheets><sheet name="시내,지방배송" r:id="r1"/></sheets></workbook>'),
 'xl/_rels/workbook.xml.rels':encode('<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>'),
 'xl/worksheets/sheet1.xml':encode('<worksheet><dimension ref="A1:F3"/><sheetData>'+title+head+old+'</sheetData></worksheet>')};
 const profiles=[{customer_name:'Original',phone:'',local_company:'NEW',destination_address:'New',source_no:40,delivery_type:'province'},
 {customer_name:'Added',phone:'02022222222',local_company:'SECOND',destination_address:'City',source_no:90,delivery_type:'city'}];
 const ctx={deliveries:profiles,shares:[],aliases:[{name_key:'original',phone_key:'',customer_registry_id:'synthetic-a'}]};
 assert.deepEqual(refreshCombinedDeliveryInputs(files,ctx),{matched:1,added:1,remarks:0,sheets:1});
 let xml=decode(files['xl/worksheets/sheet1.xml']);
 assert.ok(xml.includes(title+head));assert.match(xml,/<c r="D3" s="1"[^>]*>[\s\S]*?NEW/);
 assert.match(xml,/<c r="A6" s="1"><v>90<\/v>/);assert.ok(xml.includes('시내배송 고객 List'));
 const before=xml;assert.deepEqual(refreshCombinedDeliveryInputs(files,ctx),{matched:2,added:0,remarks:0,sheets:1});
 assert.equal(decode(files['xl/worksheets/sheet1.xml']),before);
});
