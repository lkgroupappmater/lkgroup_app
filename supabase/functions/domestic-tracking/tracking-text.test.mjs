import {test} from 'node:test';
import assert from 'node:assert/strict';
import {localizeTracking} from './tracking-text.mjs';

const make = descriptions=>({recipient_masked:false,origin:'ປາກເຊ',destination:'ວຽງຈັນ',
  events:descriptions.map(description=>({source:'carrier',description,location:'ສາງສາຂາປາກເຊ'}))});

test('HAL messages keep the exact pickup deadline and distinguish a return from loss of pickup rights',async()=>{
 const row=make([
   'ພັດສະດຸຮອດປາຍທາງແລ້ວ ທ່ານສາມາດເຂົ້າຮັບພັດສະດຸໄດ້ທີ່ສາຂາປາກເຊ ກ່ອນວັນທີ 07/01/2027 ຫາກເກີນກຳນົດພັດສະດຸຈະຖືກຕີກັບສາຂາຕົ້ນທາງ',
   'ພັດສະດຸຕີກັບຮອດສາຂາປາກເຊແລ້ວ ທ່ານສາມາດເຂົ້າຮັບພັດສະດຸໄດ້ທີ່ສາຂາປາກເຊ ກ່ອນວັນທີ 22/02/2027 ຫາກເກີນກຳນົດຖືວ່າລູກຄ້າສະລະສິດໃນການຮັບເຄື່ອງ',
   'ກໍາລັງຈັດສົ່ງໄປ ສູນຄັດແຍກປາກເຊ - TEST-01 - ເບີໂທ 00000',
   'ພັດສະດຸຮອດ ສາງສາຂາປາກເຊ - ສາງຫລືສູນທີ່ຍິງຮັບບໍ່ຖືກກັບປາຍທາງຂອງບິນ - TEST-02',
   'Already in English'
 ]);
 let calls=0;
 await localizeTracking([row],'mock',()=>{calls++});
 assert.equal(calls,0);
 const [pickup,late,moving,mismatch,other]=row.events.map(e=>e.description_i18n);
 assert.match(pickup.ko,/07\/01\/2027 이전.*팍세 지점.*반송/);
 assert.match(pickup.en,/Pakse branch before 07\/01\/2027.*returned/);
 assert.match(late.ko,/반송.*22\/02\/2027.*포기/);
 assert.match(late.en,/returned parcel.*22\/02\/2027.*forfeit/);
 assert.match(moving.ko,/팍세 분류센터.*TEST-01.*전화 00000/);
 assert.match(mismatch.en,/does not match.*TEST-02/);
 assert.equal(other,undefined);
});

test('unknown carrier phrases are batched without appended contacts, fail safely and never include hidden or staff text',async()=>{
 const unknown='ລໍຖ້າລູກຄ້າ';
 const row=make([unknown+' - ທ. ກ - ເບີໂທ 00000', unknown]);
 row.events.push({source:'staff',description:'ຂໍ້ຄວາມສ່ວນຕົວ'});
 const masked={...make(['ຊ່ອນ']),recipient_masked:true};
 const calls=[];
 await localizeTracking([row,masked],'mock',async (url,options)=>{
   const body=JSON.parse(options.body);calls.push(body);
   if(body.target_lang==='ko')throw Error('timeout');
   return Response.json({translations:['Awaiting customer']});
 });
 assert.equal(calls.length,2);
 for(const body of calls)assert.deepEqual(body.texts,[unknown]);
 assert.equal(row.events[1].description_i18n.en,'Awaiting customer');
 assert.equal(row.events[1].description_i18n.ko,undefined);
 assert.equal(row.events[1].description,unknown);
 assert.equal(row.events[2].description_i18n,undefined);
 assert.equal(masked.route_i18n,undefined);
 assert.equal(masked.events[0].description_i18n,undefined);
});

test('older scans translate coded centers and honorifics locally, keeping the original name, code and number',async()=>{
 const row=make([
   'ຮັບພັດສະດຸແລ້ວ',
   'ກໍາລັງຈັດສົ່ງໄປ ສູນຄັດແຍກປາກເຊ - DC-099 ນະຄອນຫຼວງ',
   'ຮອດສາຂາແລ້ວ – ສູນຄັດແຍກປາກເຊ - TEST-03B-ທ້າວ ກ ຂ - ເບີໂທ 00000',
   'ຮັບພັດສະດຸ - ນ. ຂ ກ',
   'ຮັບພັດສະດຸ - DC-099 ກ ຂ',
 ]);
 row.events[1].location='DC-099 ນະຄອນຫຼວງ';
 const original=structuredClone(row.events);
 let requests=0;
 await localizeTracking([row],'mock',()=>{requests++});
 assert.equal(requests,0);
 assert.deepEqual(row.events.map(({location_i18n,description_i18n,...raw})=>raw),original);
 const [,center,person,shortName,unknown]=row.events;
 assert.deepEqual(center.location_i18n,{ko:'DC-099 수도 비엔티안',en:'DC-099 Vientiane Capital'});
 assert.equal(center.description_i18n.ko,'팍세 분류센터 방면으로 이동 중입니다. · DC-099 수도 비엔티안');
 assert.equal(center.description_i18n.en,'In transit to Pakse sorting center. · DC-099 Vientiane Capital');
 assert.match(person.description_i18n.ko,/팍세 분류센터 · TEST-03B-ກ ຂ님 · 전화 00000/);
 assert.match(person.description_i18n.en,/Pakse sorting center · TEST-03B-Mr\. ກ ຂ · Tel\. 00000/);
 assert.match(shortName.description_i18n.en,/Ms\. ຂ ກ/);
 assert.match(unknown.description_i18n.ko,/DC-099 ກ ຂ/);
});

test('full history batches beyond eight unique texts, deduplicates, and isolates a language failure',async()=>{
 const texts=Array.from('ກຂຄງຈສຊຍດຕ',c=>'ລໍຖ້າ '+c);
 const row=make([...texts,texts[9]]);
 const calls=[];
 await localizeTracking([row],'mock',async(url,options)=>{
   const body=JSON.parse(options.body);
   calls.push({...body,signal:options.signal});
   if(body.target_lang==='ko'&&body.texts.includes(texts[9]))return new Response(null,{status:429});
   return Response.json({translations:body.texts.map(text=>(body.target_lang==='ko'?'대기 ':'Waiting ')+String.fromCharCode(65+texts.indexOf(text)))});
 });
 assert.equal(new Set(calls.map(c=>c.signal)).size,1);
 for(const lang of ['ko','en']){
   const batches=calls.filter(c=>c.target_lang===lang);
   assert.deepEqual(batches.map(c=>c.texts.length),[8,2]);
   assert.deepEqual(batches.flatMap(c=>c.texts),texts);
 }
 assert.equal(row.events[7].description_i18n.ko,'대기 H');
 assert.equal(row.events[9].description_i18n.ko,undefined);
 assert.equal(row.events[9].description_i18n.en,'Waiting J');
 assert.equal(row.events[10].description_i18n.en,'Waiting J');
 assert.equal(row.events[10].description,texts[9]);
});
