import test from 'node:test';
import assert from 'node:assert/strict';
import {buildCargoWorkbookResult} from './workbook.mjs';
import {createCargoListHandler} from './handler.mjs';

const enc=new TextEncoder(), dec=new TextDecoder();
const xml=s=>enc.encode(s);
const typed=(ref,text)=>'<x:c r="'+ref+'" s="1" t="inlineStr"><x:is><x:t>'+text+'</x:t></x:is></x:c>';
const numeric=(ref,n)=>'<x:c r="'+ref+'" s="2"><x:v>'+n+'</x:v></x:c>';
const row=(n,body,props='')=>'<x:row r="'+n+'" '+props+'>'+body+'</x:row>';
const rel=(id,type,target)=>'<Relationship Id="'+id+'" Type="test/'+type+'" Target="'+target+'"/>';
const intake='<x:worksheet xmlns:x="urn:test"><x:sheetFormatPr defaultRowHeight="17"/><x:cols><x:col min="2" max="2" width="18" customWidth="1"/></x:cols><x:sheetData>'+
 row(1,typed('B1','UPLOADED TITLE'))+
 row(7,typed('B7','No.')+typed('C7','수신인')+typed('D7','송장 번호')+typed('E7','수량')+typed('F7','비고')+typed('G7','입고일'))+
 row(8,typed('B8','S009')+typed('C8','OLD RECIPIENT')+numeric('E8',4))+
 row(9,typed('B9','S003')+numeric('E9',0))+row(10,'','ht="31" customHeight="1"')+
 row(12,typed('B12','S001(02)')+typed('F12','unapproved original notes'))+
 row(13,typed('B13','S005')+typed('D13','PRIVATE INVOICE'))+
 row(14,typed('B14','S004'))+
 row(15,typed('B15','총 물량')+'<x:c r="E15"><x:f>SUM(E8:E14)</x:f><x:v>999</x:v></x:c>')+
 row(16,'')+'</x:sheetData><x:mergeCells count="1"><x:mergeCell ref="B1:G1"/></x:mergeCells></x:worksheet>';
function source(sheet=intake){
 return {'xl/workbook.xml':xml('<x:workbook><x:workbookPr date1904="1"/><x:sheets><x:sheet name="물품 입고 내역" r:id="cargo"/><x:sheet name="HIDDEN" r:id="other"/></x:sheets></x:workbook>'),
  'xl/_rels/workbook.xml.rels':xml('<Relationships>'+rel('cargo','worksheet','worksheets/sheet8.xml')+rel('other','worksheet','worksheets/sheet9.xml')+rel('strings','sharedStrings','sharedStrings.xml')+'</Relationships>'),
  'xl/worksheets/sheet8.xml':xml(sheet),'xl/worksheets/sheet9.xml':xml('SECRET OTHER SHEET'),
  'xl/sharedStrings.xml':xml('<sst><si><t>SECRET OTHER PART</t></si></sst>'),'xl/vbaProject.bin':xml('PRIVATE VBA')};
}
// ZIP mechanics are exercised with the real compressor in the package integration suite.
function zip(s=source()){
 const parts={'[Content_Types].xml':xml('<Types><Default Extension="xml" ContentType="xml"/><Default Extension="rels" ContentType="rels"/></Types>'),
  '_rels/.rels':xml('<Relationships>'+rel('wb','officeDocument','xl/workbook.xml')+'</Relationships>'),
  'xl/workbook.xml':xml('<x:workbook><x:sheets><x:sheet name="Cargo" sheetId="1" r:id="s"/></x:sheets></x:workbook>'),
  'xl/_rels/workbook.xml.rels':xml('<Relationships>'+rel('s','worksheet','worksheets/sheet1.xml')+'</Relationships>'),
  'xl/worksheets/sheet1.xml':xml('<x:worksheet><x:dimension ref="A1:Q6"/><x:sheetData><x:row r="6"><x:c r="B6" s="1"/></x:row></x:sheetData></x:worksheet>')};
 return {unzipSync(_bytes,options){const original=typeof s==='function'?s(_bytes):s;return options?Object.fromEntries(Object.entries(original).filter(([name,value])=>options.filter({name,originalSize:value.length}))):{...parts};},zipSync(parts){return parts;}};
}
const meta={route:'Test',year:2026,voyage:'07',language:'ko',layoutSource:'voyage',fullForm:true};
const rows=[{box_number:'S001(02)',consignee_name:'CURRENT',quantity:0,invoice_number:'00017',received_at:'2026-12-04'},
 {box_number:'S009',quantity:2,notes:'literal $& <value>'},{box_number:'NEW-01',quantity:3}];
const sheetOf=out=>dec.decode(out.bytes['xl/worksheets/sheet1.xml']);
const cell=(s,r)=>s.match(new RegExp('<(?:x:)?c r="'+r+'"[^>]*?(?:/>|>[\\s\\S]*?</(?:x:)?c>)'))?.[0]??'';
test('uploaded coordinates, gap, trailing row, zero and split IDs survive DB refresh',()=>{
 const out=buildCargoWorkbookResult(rows,meta,zip(),new Uint8Array(1)),s=sheetOf(out);
 assert.equal(out.layoutSource,'voyage');assert.match(cell(s,'B8'),/S009/);assert.match(cell(s,'E8'),/<v>2<\/v>/);
 assert.match(cell(s,'B9'),/S003/);assert.match(cell(s,'E9'),/<v>0<\/v>/);assert.match(s,/<row r="10" ht="31" customHeight="1"><\/row>/);
 assert.doesNotMatch(s,/<row r="11"/);assert.match(cell(s,'B12'),/S001\(02\)/);assert.match(cell(s,'D12'),/00017/);assert.match(cell(s,'E12'),/<v>0<\/v>/);
 assert.match(cell(s,'C12'),/CURRENT/);assert.match(cell(s,'F8'),/literal \$&amp; &lt;value&gt;/);assert.equal(cell(s,'E14'),'');
 assert.match(s,/<row r="16"><\/row>/);assert.match(cell(s,'B17'),/NEW-01/);assert.match(cell(s,'E15'),/<v>5<\/v>/);
 assert.match(cell(s,'G12'),new RegExp('<v>'+(Date.UTC(2026,11,4)/86400000+24107)+'</v>'));
 assert.match(dec.decode(out.bytes['xl/workbook.xml']),/date1904="1"/);
 assert.match(s,/width="18"/);assert.match(s,/mergeCell ref="B1:G1"/);assert.match(cell(s,'B1'),/UPLOADED TITLE/);
 for(const part of Object.values(out.bytes))assert.doesNotMatch(dec.decode(part),/OLD RECIPIENT|PRIVATE INVOICE|unapproved original|SECRET OTHER|PRIVATE VBA/);
});
test('partner export retains coordinates while showing only the caller’s authorized DB values',()=>{
 const out=buildCargoWorkbookResult([rows[0]],{...meta,fullForm:false,language:'en'},zip(),new Uint8Array(1)),s=sheetOf(out);
 assert.match(cell(s,'B12'),/S001\(02\)/);assert.match(cell(s,'C7'),/Consignee/);
 assert.match(cell(s,'B9'),/S003/);assert.match(cell(s,'E9'),/<v>0<\/v>/);
 assert.doesNotMatch(s,/S005|S009|UPLOADED TITLE|PRIVATE|OLD RECIPIENT|unapproved/);assert.match(cell(s,'E15'),/<v>0<\/v>/);
});
test('repeated preprinted blocks keep both rows, filling the best matching source record once',()=>{
 const copy=intake.replace(row(10,'','ht="31" customHeight="1"'),row(10,typed('B10','S001(02)')+numeric('E10',0)))
  .replace(row(14,typed('B14','S004')),row(14,typed('B14','S009')+typed('D14','TRACK-9')));
 const input=[rows[0],{box_number:'S009',invoice_number:'TRACK-9',quantity:6}];
 const s=sheetOf(buildCargoWorkbookResult(input,meta,zip(source(copy)),new Uint8Array(1)));
 assert.match(cell(s,'B10'),/S001/);assert.match(cell(s,'E10'),/<v>0<\/v>/);assert.match(cell(s,'C12'),/CURRENT/);
 assert.match(cell(s,'B8'),/S009/);assert.doesNotMatch(cell(s,'E8'),/<v>/);assert.match(cell(s,'E14'),/<v>6<\/v>/);
});
test('a subtotal does not discard placeholders in a second cargo block',()=>{
 const modified=intake.replace(row(14,typed('B14','S004')), row(14,typed('B14','소계'))).replace(row(16,''),row(16,typed('B16','S210')+numeric('E16',0)));
 const s=sheetOf(buildCargoWorkbookResult([],meta,zip(source(modified)),new Uint8Array(1)));
 assert.match(cell(s,'B16'),/S210/);assert.match(cell(s,'E16'),/<v>0<\/v>/);
});
test('valid workbooks without intake sheets and DB-only voyages preserve numeric gaps',()=>{
 const missing=source();missing['xl/workbook.xml']=xml('<workbook><sheets><sheet name="Rates" r:id="cargo"/></sheets></workbook>');
 assert.equal(buildCargoWorkbookResult(rows,meta,zip(missing),new Uint8Array(1)).layoutSource,'numbered');
 const invalid=source('<x:worksheet><x:sheetData/></x:worksheet>');
 assert.throws(()=>buildCargoWorkbookResult(rows,meta,zip(invalid),new Uint8Array(1)),/수량 열/);
 const input=[{box_number:'B10-01',quantity:1},{box_number:'B10-04',quantity:0,notes:'literal $&'}];
 const out=buildCargoWorkbookResult(input,{...meta,layoutSource:'base'},zip(missing),new Uint8Array(1)),s=sheetOf(out);
 assert.equal(out.layoutSource,'numbered');assert.match(cell(s,'B6'),/B10-01/);assert.match(cell(s,'B9'),/B10-04/);assert.match(cell(s,'P9'),/literal \$&amp;/);
 assert.doesNotMatch(s,/r="B7"|r="B8"/);
});

function handlerHarness({role='staff',rows:visible=[],voyagePath='voyage.xlsx',failed=false,pages,sourceParts}={}){
 let uploads=0,formReads=0,reads=0;const paths=[];
 function createClient(_url,key){
  const reader=key==='anon';
  return {
   auth:{getUser:async()=>({data:{user:{id:'fixture'}}})},
   rpc:async()=>({data:[{route_key:'test',display_name:'Test route'}]}),
   from(table){
    const q={select(){return q;},eq(){return q;},is(){return q;},order(){return q;},limit(){return q;},gt(){return q;},
     async maybeSingle(){
      if(table==='profiles')return {data:{role,approval_status:'approved',deletion_status:'active'}};
      formReads++;if(table==='shipment_excel_templates')return {data:voyagePath?{storage_path:voyagePath}:null};
      return {data:{storage_path:'base.xlsx'}};
     },then(resolve,reject){assert.equal(reader,true);assert.equal(table,'shipments');return Promise.resolve({data:pages?pages[reads++]:visible}).then(resolve,reject);}
    };return q;
   },
   storage:{from(bucket){return {async download(path){assert.equal(bucket,'shipment-excel-templates');paths.push(path);return failed?{error:{message:'missing'}}:{data:new Blob([path])};},
    async upload(){assert.equal(bucket,'shipment-excel-exports');uploads++;return {};}};}}
  };
 }
 const run=()=>createCargoListHandler({createClient,url:'fixture',serviceKey:'service',anonKey:'anon',zip:zip(sourceParts),uuid:()=>'fixed'})(new Request('https://example.test',{method:'POST',headers:{Authorization:'Bearer test-fixture'},body:JSON.stringify({route_key:'test',shipment_year:2026,voyage:'07'})}));
 return {run,paths,stats:()=>({uploads,formReads,reads})};
}
test('normal download chooses exactly the selected voyage, and supports an empty operational intake form',async()=>{
 const h=handlerHarness();const res=await h.run();assert.equal(res.status,200);const reply=await res.json();
 assert.equal(reply.shipment_count,0);assert.equal(reply.layout_source,'voyage');assert.deepEqual(h.paths,['voyage.xlsx']);assert.equal(h.stats().uploads,1);
});
test('partner without visible cargo cannot read the form, and a missing registered file does not publish a compacted list',async()=>{
 const p=handlerHarness({role:'partner'});assert.equal((await p.run()).status,404);assert.equal(p.stats().formReads,0);
 const h=handlerHarness({rows,failed:true});assert.equal((await h.run()).status,500);assert.equal(h.stats().uploads,0);
 const base=handlerHarness({rows,voyagePath:null});assert.equal((await base.run()).status,200);assert.deepEqual(base.paths,['base.xlsx']);
});
test('a regional voyage workbook without an intake sheet falls back to its route form',async()=>{
 const sourceParts=bytes=>{
  const parts=source();if(dec.decode(bytes)==='voyage.xlsx')parts['xl/workbook.xml']=xml('<workbook><sheets><sheet name="Airline data" r:id="cargo"/></sheets></workbook>');
  return parts;
 };
 const h=handlerHarness({rows,sourceParts}),res=await h.run();
 assert.equal(res.status,200);assert.equal((await res.json()).layout_source,'base');assert.deepEqual(h.paths,['voyage.xlsx','base.xlsx']);
});
test('more than one thousand permitted records pass through the same export',async()=>{
 const many=Array.from({length:1001},(_,i)=>({id:i+1,box_number:'X'+(i+1),quantity:1}));
 const h=handlerHarness({pages:[many.slice(0,1000),many.slice(1000)]});const result=await h.run();
 assert.equal(result.status,200);assert.equal((await result.json()).shipment_count,1001);assert.equal(h.stats().reads,2);
});
