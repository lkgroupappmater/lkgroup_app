import assert from 'node:assert/strict';
import test from 'node:test';
import {createSeaFormulaHandler} from './sea-formula-handler.mjs';
import {prepareSeaFormulas,readSeaCheckedFormulas,seaContext} from './workbook-formula-checks.mjs';
import {createWorkbookFinalizer} from './workbook-finalizer-handler.mjs';

const meta={route:'kr_la_sea',year:'2026',voyage:'V00',file_name:'TEST_2026_V00_SHIPMENTS.xlsm'};
const url=params=>'https://example.invalid/'+ '?' + new URLSearchParams({...meta,...params});
const post=(params={},token='internal')=>new Request(url(params),{method:'POST',headers:{Authorization:'Bearer '+token},body:new Uint8Array([1])});
test('only authenticated Sea BASE transformation can reach workbook code',async()=>{
 let runs=0;
 const worker=createSeaFormulaHandler({serviceKey:'internal',unpack:async()=>({}),pack:async()=>new Uint8Array([4]),
   prepareSeaFormulas(){runs++;}});
 assert.equal((await worker(new Request(url({})))).status,405);
 assert.equal((await worker(post({},'member'))).status,403);
 for(const params of [{route:'kr_la_air'},{voyage:'V82'},{file_name:'different.xlsx'}])assert.equal((await worker(post(params))).status,400);
 assert.equal(runs,0);const ok=await worker(post());assert.equal(ok.status,200);assert.equal(ok.headers.get('content-type'),'application/octet-stream');assert.equal(runs,1);
});
test('forged intermediate data and missing or unsuccessful formula checks cannot be stored',()=>{
 const bytes=new TextEncoder().encode('{"version":1,"integrity":{"shared_formula_errors":5}}');
 const m={route:'kr_la_sea',voyage:'V00'};
 for(const key of [seaContext,'_lk_internal_identity_context.json','_lk_internal_delivery_layout.xlsm']){
   assert.throws(()=>prepareSeaFormulas({[key]:bytes},m),/Invalid Sea BASE formula input/);
 }
 assert.throws(()=>readSeaCheckedFormulas({},m),/Missing/);
 assert.throws(()=>readSeaCheckedFormulas({[seaContext]:bytes},m),/Invalid/);
 assert.throws(()=>readSeaCheckedFormulas({[seaContext]:bytes},{route:'kr_la_sea',voyage:'V04'}),/Missing/);
});
test('storage finalizer fails closed if its fixed internal formula stage fails',async()=>{
 let calls=0;
 const handler=createWorkbookFinalizer({url:'https://example.invalid',serviceKey:'internal',createClient:()=>({storage:{from:()=>({upload:()=>assert.fail('unexpected upload')})}}),
   finishSeaWorkbook:()=>assert.fail('unverified archive'),request:async(url,args)=>{calls++;assert.equal(url.pathname,'/functions/v1/prepare-sea-base-formulas');assert.equal(args.headers.Authorization,'Bearer internal');return new Response(null,{status:500});},reportError:()=>{}});
 const r=await handler(post());assert.equal(r.status,500);assert.equal(calls,1);
});

import {validateWorkbookFormulas} from './workbook-integrity.mjs';
test('chunked Sea formula validation keeps cross-boundary duplicate and shared-group checks',()=>{
 const enc=new TextEncoder();
 // The long string is plain cell text. The group crosses multiple scan chunks.
 const pad='<c r="C1" t="inlineStr"><is><t>'+'z'.repeat(2*1024*1024)+'</t></is></c>';
 const xml=(end='')=>enc.encode('<worksheet><sheetData><row r="1"><c r="A1"><f t="shared" si="0" ref="A1:B1">1</f><v>1</v></c>'+pad+'<c r="B1"><f t="shared" si="0"/><v>1</v></c>'+end+'</row></sheetData></worksheet>');
 const good={'xl/worksheets/a.xml':xml()};
 assert.deepEqual(validateWorkbookFormulas(good),validateWorkbookFormulas(good,{bounded:true}));
 for(const bad of ['<c r="A1"><v>2</v></c>','<c r="D1"><f t="shared" si="0"/><v>1</v></c>','<c r="D1"><f>1</f><f>2</f></c>']){
  const files={'xl/worksheets/bad.xml':xml(bad)};
  let original='';try{validateWorkbookFormulas(files);}catch(e){original=e.message;}
  assert.ok(original); assert.throws(()=>validateWorkbookFormulas(files,{bounded:true}),err=>err.message===original);
 }
});
