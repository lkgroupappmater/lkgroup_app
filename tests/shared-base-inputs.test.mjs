import test from 'node:test';
import assert from 'node:assert/strict';
import {applyCustomerIdWorkbook,sheetPath} from '../supabase/functions/export-shipment-excel/customer-id-workbook.mjs';
import {baseRuleInventory} from '../supabase/functions/export-shipment-excel/base-rule-sections.mjs';
import {styleTables} from '../supabase/functions/export-shipment-excel/template-style-guard.mjs';

const read=(files,path)=>new TextDecoder().decode(files[path]);
function workbook(){
 const entries={
  'xl/workbook.xml':'<workbook><sheets><sheet name="Original" sheetId="1" r:id="rId1"/></sheets></workbook>',
  'xl/_rels/workbook.xml.rels':'<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>',
  'xl/worksheets/sheet1.xml':'<worksheet><sheetData><row r="1"/></sheetData></worksheet>',
  'xl/styles.xml':'<styleSheet><fonts count="1"><font><sz val="11"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf fillId="0"/></cellStyleXfs><cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs></styleSheet>',
  '[Content_Types].xml':'<Types></Types>'
 };
 return Object.fromEntries(Object.entries(entries).map(([k,v])=>[k,new TextEncoder().encode(v)]));
}
const customer={id:1,delivery_type:'province',customer_name:'Example A',alternate_name:'Receiver',phone:'02011112222',paid_by:'Payer',local_company:'Carrier',destination_address:'Address 1',notes:'Call first',original_source_no:62,source_no:62,preferred:true,active:true};
const content={customers:[],aliases:[],sources:[],deliveries:[customer],shares:[{id:1,source_no:1,customer_name:'Example A',phone:'02011112222',content:'Deliver & confirm',active:true}]};
const apply=(files,data=content,base=true)=>applyCustomerIdWorkbook(files,data,{base,preserveSharedMasters:false});
test('BASE creates missing editable blocks, then reflects a change and deletion without accumulating sheets or styles',()=>{
 const files=workbook(),original=files['xl/worksheets/sheet1.xml'];
 apply(files);
 const deliveries=sheetPath(files,'시내·지방배송'),remarks=sheetPath(files,'Remark 및 특이사항'),before=read(files,deliveries),styles=read(files,'xl/styles.xml');
 assert.notEqual(deliveries,remarks);
 assert.deepEqual(baseRuleInventory(files).sections,['city','province','remark']);
 assert.match(before,/Call first/);assert.match(before,/시내배송 고객 목록/);
 assert.match(read(files,remarks),/Deliver &amp; confirm/);
 assert.equal(styleTables(styles).cellXfs.length,2);
 apply(files);
 assert.equal(read(files,deliveries),before);assert.equal(read(files,'xl/styles.xml'),styles);
 apply(files,{...content,deliveries:[{...customer,destination_address:'Address 2',preferred:false}],shares:[]});
 assert.doesNotMatch(read(files,deliveries),/Address 1/);assert.match(read(files,deliveries),/Address 2/);
 assert.doesNotMatch(read(files,remarks),/Deliver &amp; confirm/);assert.equal(files['xl/worksheets/sheet1.xml'],original);
});
test('numbered voyages do not gain common input forms',()=>{
 const files=workbook();apply(files,content,false);
 assert.equal(sheetPath(files,'시내·지방배송'),null);assert.equal(sheetPath(files,'Remark 및 특이사항'),null);
});
test('a user worksheet with the Remark name and unknown headers is not overwritten',()=>{
 const files=workbook(),w='xl/workbook.xml';files[w]=new TextEncoder().encode(read(files,w).replace('name="Original"','name="Remark 및 특이사항"'));
 const part=files['xl/worksheets/sheet1.xml'];
 assert.throws(()=>apply(files),/B2/);assert.equal(files['xl/worksheets/sheet1.xml'],part);
});
test('legacy combined Remark only clears an exact DB deletion and preserves formulas and manual notes',()=>{
 const files=workbook(),w='xl/workbook.xml',part='xl/worksheets/sheet1.xml';
 files[w]=new TextEncoder().encode(read(files,w).replace('name="Original"','name="시내·지방배송"'));
 const rows=[
  ['지방배송 고객 목록'],['No.','이름','전화번호','배송지'],['시내배송 고객 목록'],['No.','이름','전화번호','배송지'],
  ['명세서 선공유 고객 목록'],['No.','이름','전화번호','내용','Internal'],
  ['1','Deleted','02012345678','Old note','Keep me'],
  ['2','Deleted','02012345678','Manual note','Keep also'],
  ['3','Deleted','02087654321','Old note','Unmatched phone'],
  ['4','Formula','02011111111','formula','Formula helper'],
  ['5','Restored','02022222222','Prior','Restored helper']
 ];
 const xml='<worksheet><sheetData>'+rows.map((row,i)=>'<row r="'+(i+1)+'">'+row.map((v,j)=>{
  const ref=String.fromCharCode(65+j)+(i+1);
  return ref==='D10'?'<c r="D10" t="str"><f>A1</f><v>Calculated</v></c>':'<c r="'+ref+'" t="inlineStr"><is><t>'+v+'</t></is></c>';
 }).join('')+'</row>').join('')+'</sheetData></worksheet>';
 const route_key='test',active={route_key,source_no:5,customer_name:'Restored',phone:'02022222222',content:'Re-added rule',active:true};
 const deleted={route_key,customer_name:'Deleted',phone:'02012345678',content:'Old note'};
 const data={...content,deliveries:[],shares:[active],route_key,remark_removals:[deleted,{...active,content:'Prior'},{route_key,customer_name:'Formula',phone:'02011111111',content:'Calculated'}]};
 const reset=()=>{files[part]=new TextEncoder().encode(xml);};
 for(const overrides of [{remark_removals:[]},{route_key:'another'},{shares:undefined}]){
  reset();apply(files,{...data,...overrides});assert.match(read(files,part),/r="B7"[^>]*><is><t>Deleted/);
 }
 reset();apply(files,data,false);assert.match(read(files,part),/r="B7"[^>]*><is><t>Deleted/);
 reset();apply(files,data);
 const written=read(files,part),r7=written.match(/<row r="7">[\s\S]*?<\/row>/)[0];
 assert.doesNotMatch(r7,/Deleted|02012345678|Old note/);assert.match(r7,/Keep me/);assert.match(r7,/r="A7"[^>]*><is><t>1/);
 assert.match(written,/Manual note/);assert.match(written,/02087654321/);assert.match(written,/<f>A1<\/f><v>Calculated/);assert.match(written,/Re-added rule/);
});
