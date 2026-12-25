import test from 'node:test';
import assert from 'node:assert/strict';
import {normalizeDrafts,validateReviewed} from './validation.mjs';

const hal='VTE11122233344',ans='8260000012345';
const scan=(waybills, codes=[], cached=false)=>normalizeDrafts({waybills},codes,cached);
const pair=rows=>rows.map(d=>[d.tracking_number,d.carrier]);
const blank={carrier:'',carrier_text:'',tracking_text:'',tracking_number:''};

test('checksum-verified receipt barcodes select the courier on new and stored drafts even without OCR',()=>{
  for (const [code,carrier] of [[hal,'HAL'],[ans,'ANS']]) {
    const only=scan([],[code,code]);
    const legacy={tracking_number:code,decoded_barcode:code,carrier:''};
    for (const result of [only,scan([legacy],[],true),scan(only,[],true),scan([blank],[code]),
        scan([{...blank,tracking_text:code,tracking_number:code}],[code])]) {
      assert.deepEqual(pair(result),[[code,carrier]]);
      assert.equal(result[0].decoded_barcode,code);
      assert.throws(()=>validateReviewed(result,[]),/REVIEW_REQUIRED/);
    }
    assert.equal(scan([legacy])[0].carrier,''); // an OCR field cannot forge a decoded barcode
  }
});

test('printed evidence, conflicts and unrelated numbers are protected',()=>{
  for (const n of ['8250000012345','9260000012345','9000012345678']) assert.equal(scan([],[n])[0].carrier,'');
  for (const n of ['826123','826000001234','82600000123456','VTE1234','02012345678']) assert.deepEqual(scan([],[n]),[]);
  assert.equal(scan([{...blank,carrier_text:'HAL / ANS'}],[ans])[0].carrier,'');
  assert.equal(scan([{...blank,carrier_text:'Post-X',tracking_text:ans,tracking_number:ans}],[ans])[0].carrier,'LAOPOST');
  assert.equal(scan([{...blank,carrier_text:'ANOUSITHEXPRESS',tracking_text:ans}])[0].carrier,'ANS');
  assert.equal(scan([{...blank,carrier_text:'HALEXPRESS',tracking_text:hal}])[0].carrier,'HAL');
  const conflict=scan([{...blank,tracking_text:hal,tracking_number:hal}],[ans]);
  assert.equal(conflict[0].barcode_conflict,true);
  assert.deepEqual(pair(scan(conflict,[],true)),[['','']]);
});

test('J&T and Mixay require full physical barcodes and unambiguous matching',()=>{
  const jt='JTLA123456789012', vt='VT1234567890123', printed='VT123-45678-90123';
  for (const invalid of ['JTLA12345678901','XXJTLA123456789012','VT123-4567890123','VT12345678901234']) {
    assert.deepEqual(scan([],[invalid]),[]);
  }
  assert.deepEqual(pair(scan([blank],[jt])),[[jt,'JT']]);
  assert.deepEqual(pair(scan([{...blank,tracking_text:printed}],[vt])),[[printed,'MIXAY']]);
  assert.equal(scan([{...blank,tracking_text:jt,decoded_barcode:jt}])[0].carrier,'');
  assert.equal(scan([{...blank,carrier_text:'HAL'}],[jt])[0].barcode_conflict,true);
  assert.equal(scan([{...blank,tracking_text:'JTLA123456789013'}],[jt])[0].barcode_conflict,true);
  const rows = [{...blank,tracking_text:vt},{...blank,tracking_text:jt},blank];
  assert.deepEqual(pair(scan(rows,[jt,vt])),[[vt,'MIXAY'],[jt,'JT'],['','']]);
});

test('group photos retain number-to-recipient mapping and never fill an ambiguous row',()=>{
  const rows=[{...blank,tracking_text:ans,receiver_name:'A'},{...blank,tracking_text:hal,receiver_name:'B'},blank];
  const result=scan(rows,[hal,ans]);
  assert.deepEqual(pair(result),[[ans,'ANS'],[hal,'HAL'],['','']]);
  assert.deepEqual(result.map(r=>r.receiver_name),['A','B','']);
  assert.deepEqual(pair(scan([blank],[hal,ans])),[['','']]);
});
