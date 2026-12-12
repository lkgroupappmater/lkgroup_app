import test from 'node:test';
import assert from 'node:assert/strict';
import {translateRequest} from './translate.ts';

const bearer = 'Bearer fixture';
const json = value => new Response(JSON.stringify(value),{headers:{'Content-Type':'application/json'}});
const outage = async () => new Response('', {status:503});
const base = {target_language:'lo',texts:['한국 → 라오스 해상','scheduled'],text_fields:['route','status']};

test('company endpoint receives isolated fields, signed account, and stable language codes', async () => {
  const calls=[];
  const receive=async(url,opts)=>{
    calls.push([url,opts]);
    const {texts,source_lang,target_lang}=JSON.parse(opts.body);
    assert.equal(url,'https://lkgrouptrading.com/api/translate');
    assert.equal(opts.headers.Authorization,bearer);
    assert.equal(opts.redirect,'error');
    assert.equal(target_lang,'lo');
    return json({translations:texts.map((_,i)=>source_lang==='ko'?'ລາວ'+i:'ກຳນົດແລ້ວ')});
  };
  const {status,body}=await translateRequest(base,bearer,receive);
  assert.equal(status,200);
  assert.deepEqual(body.translations,['ລາວ0','ກຳນົດແລ້ວ']);
  assert.equal(calls.length,2);
});
test('validates language and field count instead of truncating',async()=>{
  for (const body of [{target_language:'fr',texts:[]},{target_language:'en',source_language:'xx',texts:[]},{target_language:'en',texts:Array(31).fill('x')},{target_language:'en',texts:[2]}]){
    assert.equal((await translateRequest(body,bearer,()=>assert.fail('Should not call translator'))).status,400);
  }
});
test('long notices are split into bounded UTF-8 chunks and maintain lines and order',async()=>{
  const phrase='도착일과 출고일은 12월 24일입니다. ';
  const source=phrase.repeat(162)+'\r\n\n전달 사항';
  const {body,status}=await translateRequest({texts:[source,'','  \r\n'],target_language:'en'},bearer,async(_,opts)=>{
    const {texts}=JSON.parse(opts.body);
    assert.ok(texts.length<=8);
    for (const chunk of texts) assert.ok(Buffer.byteLength(chunk)<=384);
    return json({translations:texts.map(t=>t.replaceAll('도착일과 출고일은 12월 24일입니다.','Arrival and dispatch are on December 24.').replace('전달 사항','Notes'))});
  });
  assert.equal(status,200);
  assert.deepEqual(body.translations,['Arrival and dispatch are on December 24. '.repeat(162)+'\r\n\nNotes','','  \r\n']);
});
test('new clients and site text tools get recoverable error on incomplete or unavailable service',async()=>{
  const faults=[outage,async()=>json({translations:[]}),async()=>{throw Error('unavailable')},async()=>json({translations:['การจัดส่ง']})];
  for (const fetcher of faults) {
    assert.equal((await translateRequest({...base,allow_deferred:false},bearer,fetcher)).status,503);
    assert.equal((await translateRequest({target_language:'lo',texts:['자유 번역']},bearer,fetcher)).status,503);
  }
});
test('legacy managed edits can save originals pending DB normalization',async()=>{
  assert.deepEqual(await translateRequest(base,bearer,outage),{status:200,body:{deferred:true,translations:base.texts}});
});
test('already-target text, dates, and literal numeric lines make no model requests',async()=>{
  const inputs=['Warehouse','12:30','\r\n','2026-12-24'];
  const {body}=await translateRequest({target_language:'en',texts:inputs},bearer,()=>assert.fail());
  assert.deepEqual(body.translations,inputs);
});
test('never sends URLs to inference or modifies long encoded links',async()=>{
  const url='https://example.test/'+('segment%20'.repeat(200))+'?id=S100';
  const {body,status}=await translateRequest({target_language:'en',texts:['주소 '+url+' 입니다.']},bearer,async(_,opts)=>{
    const {texts}=JSON.parse(opts.body);
    assert.deepEqual(texts,['주소','입니다.']);
    return json({translations:['Address','follows.']});
  });
  assert.equal(status,200);
  assert.deepEqual(body.translations,['Address '+url+' follows.']);
});
