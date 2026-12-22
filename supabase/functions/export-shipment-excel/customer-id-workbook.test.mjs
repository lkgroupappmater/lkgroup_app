import test from 'node:test';import assert from 'node:assert/strict';
import {phoneKey,phoneTokens,specialName,statementCode,makeIdentityTables,identityCargoFormulas} from './customer-id-workbook.mjs';
import {customerCodeJson,normalizeCustomerCode} from '../waybill-intake/customer-code.mjs';
const customer={id:'a',customer_no:23,name:'이경희',phone:'020 5555 1234',name_key:'이경희',phone_key:'02055551234'};
const profile={id:1,customer_name:'영문 수령인',alternate_name:'English Receiver',company_name:'',phone:'020 5555 1234',phone_display:'',delivery_type:'province',source_row:3,preferred:true};
const context={customers:[customer],aliases:[],deliveries:[profile],reviews:[]};
test('LK presentation preserves numeric identity and every digit',()=>{
 assert.equal(normalizeCustomerCode('LK 0023'),'023');assert.equal(normalizeCustomerCode('900023'),'900023');assert.equal(normalizeCustomerCode('LKS 0023'),null);
 assert.equal(JSON.stringify({customer_code:'023',id:23},customerCodeJson),'{"customer_code":"LK 0023","id":23}');assert.equal(statementCode('LKTL',123456),'LKTL 123456');
});
test('only explicit special phrases receive the 9 statement prefix',()=>{
 for(const name of ['이경희','곽낭아/이경희','이관택/정유은','JJ 2 SDG/이경희'])assert.equal(specialName(name),false);
 for(const name of ['수취인 불명 / 이경희','비엔티엔 픽업 / 이경희','시내 픽업 / 이경희','운임 따로 지불 / 이경희'])assert.equal(specialName(name),true);
 assert.equal(statementCode('LKS',23,true),'LKS 9023');
});
test('complete phone normalization compares individual numbers, not a suffix',()=>{
 assert.equal(phoneKey('+856 20 5555 1234'),'02055551234');assert.deepEqual(phoneTokens('020 5555 1234 / 020 9999 1234'),['02055551234','02099991234']);assert.notEqual(phoneKey('02055551234'),phoneKey('03055551234'));
});
test('phone-only and name-only matches require review',()=>{
 const tables=makeIdentityTables(context,{prefix:'LKS',deliveryRefs:new Map([[1,'L|3']]),cargoLast:12});const row=tables.delivery.find(r=>r[0]==='이경희|p02055551234');assert.equal(row[2],'');assert.equal(row[3].value,'확인 필요');
 const exact=makeIdentityTables({...context,deliveries:[{...profile,customer_name:'이경희'}]},{prefix:'LKS',deliveryRefs:new Map([[1,'L|3']]),cargoLast:12});assert.equal(exact.delivery.find(r=>r[0]==='이경희|p02055551234')[2],'L|3');
});
test('a reviewed delivery confirmation never merges customer IDs',()=>{
 const tables=makeIdentityTables({...context,customers:[customer,{...customer,id:'b',customer_no:509,name:'곽낭아/이경희',name_key:'곽낭아/이경희'}],deliveries:[{...profile,fingerprint:'version1'}],reviews:[{delivery_profile_id:1,name_key:'이경희',phone_key:customer.phone_key,profile_fingerprint:'version1',approved:true}]},{prefix:'LKS',deliveryRefs:new Map([[1,'L|3']])});
 assert.equal(tables.ids.find(r=>r[0]==='곽낭아/이경희|p02055551234')[3],509);assert.equal(tables.delivery.find(r=>r[0]==='이경희|p02055551234')[2],'L|3');assert.equal(tables.delivery.find(r=>r[0]==='곽낭아/이경희|p02055551234')[2],'');
});

const mergedCustomer={id:'merged',customer_no:128,name:'입고 이름 / Delivery Name',phone:'02011110001 / 02022220002',name_key:'입고이름/deliveryname',phone_key:'0201111000102022220002'};
const mergedProfile={...profile,id:501,customer_name:'Delivery Name',alternate_name:'Delivery Name',phone:'02022220002',fingerprint:'current'};
const mergedContext={customers:[mergedCustomer],aliases:[{customer_registry_id:'merged',name_key:'입고이름',phone_key:'02011110001'},{customer_registry_id:'merged',name_key:'deliveryname',phone_key:'02022220002'}],deliveries:[mergedProfile],reviews:[]};
const mergedRow=ctx=>makeIdentityTables(ctx,{prefix:'LKS',deliveryRefs:new Map([[501,'L|7'],[502,'L|8']])}).delivery.find(r=>r[0]==='입고이름|p02011110001');
test('saved merged aliases connect different names and complete phones to one delivery',()=>{
 const row=mergedRow(mergedContext);assert.equal(row[2],'L|7');assert.equal(row[3].value,'확정');
 const special=makeIdentityTables(mergedContext,{prefix:'LKS',shipments:[{consignee_name:'수취인 불명 / 입고 이름',consignee_phone:'02011110001'}],deliveryRefs:new Map([[501,'L|7']])});
 assert.equal(special.delivery.find(r=>r[0]==='입고이름|p02011110001')[2],'L|7');
});
test('merged identity requires review when more than one delivery profile exists',()=>{
 const row=mergedRow({...mergedContext,deliveries:[mergedProfile,{...mergedProfile,id:502,destination_address:'다른 배송지'}]});
 assert.equal(row[2],'');assert.equal(row[3].value,'확인 필요');assert.match(row[8],/\|501\|/);assert.match(row[8],/\|502\|/);
});
test('excluded profiles remain excluded after identity merging; current approvals select an address',()=>{
 const review={name_key:'입고이름',phone_key:'02011110001',delivery_profile_id:501,profile_fingerprint:'current',approved:false};
 const excluded=mergedRow({...mergedContext,reviews:[review]});assert.equal(excluded[2],'');assert.equal(excluded[8],'');
 const ctx={...mergedContext,deliveries:[mergedProfile,{...mergedProfile,id:502}],reviews:[{...review,approved:true}]};assert.equal(mergedRow(ctx)[2],'L|7');
 ctx.reviews[0].profile_fingerprint='old';assert.equal(mergedRow(ctx)[2],'');
});
test('a conflicting full pair and a source-only link cannot infer a shared delivery identity',()=>{
 const ambiguous={...mergedCustomer,id:'other',customer_no:129,name:'입고 이름',phone:'02011110001',name_key:'입고이름',phone_key:'02011110001'};
 assert.equal(mergedRow({...mergedContext,customers:[mergedCustomer,ambiguous]})[2],'');
 const ctx={...mergedContext,aliases:mergedContext.aliases.slice(1),sources:[{customer_no:128,source_name:'입고 이름',source_phone:'02011110001'}]};
 assert.equal(mergedRow(ctx)[2],'');
});
test('missing phone information cannot confirm a delivery through identity alone',()=>{
 const ctx={...mergedContext,aliases:[...mergedContext.aliases,{customer_registry_id:'merged',name_key:'이름만',phone_key:''}]};
 const row=makeIdentityTables(ctx,{prefix:'LKS',deliveryRefs:new Map([[501,'L|7']])}).delivery.find(r=>r[0]==='이름만|p');
 assert.equal(row[2],'');
});
test('identity fallback does not replace an existing exact-name and phone delivery',()=>{
 const ctx={...mergedContext,deliveries:[{...mergedProfile,id:501,source_row:99},{...mergedProfile,id:502,customer_name:'Separate company',alternate_name:'입고 이름',phone:'02011110001',source_row:1}]};
 assert.equal(mergedRow(ctx)[2],'L|8');
});
test('locked and manual numbers override generated numbers independently',()=>{
 const tables=makeIdentityTables(context,{prefix:'LKS',shipments:[{customer_no:23,consignee_name:'이경희',receipt_number:'LKS 17',receipt_number_locked:true}]});const r=tables.controls.find(r=>r[0]==='ID|23|0');assert.equal(r[3],'LKS 0023');assert.equal(r[5],'잠금');assert.equal(r[6],'LKS 17');assert.equal(r[7].value,'LKS 17');
 const f=identityCargoFormulas(6,1005,800,700,900,'LKS');assert.match(f.N,/명세서 번호 관리/);assert.match(f.AB,/\$BJ\$6:\$BJ\$1005/);assert.match(f.BJ,/BC6/);assert.doesNotMatch(f.N,/AB6/);
});

test('historical receipts remain separate even after customer IDs merge',()=>{
 const shipments=[{customer_no:23,consignee_name:'이경희',receipt_number:'LKS 05'},{customer_no:23,consignee_name:'이경희',receipt_number:'LKS 61'},{customer_no:null,consignee_name:'수취인 불명',receipt_number:'LKS XX'}];
 const {controls}=makeIdentityTables({...context,numberingMode:'legacy'},{prefix:'LKS',shipments});
 assert.deepEqual(controls.slice(5).map(r=>r[0]),['LEGACY|LKS 05','LEGACY|LKS 61','LEGACY|LKS XX']);
 assert.deepEqual(controls.slice(5).map(r=>r[7].value),['LKS 05','LKS 61','LKS XX']);
 assert.equal(controls[5][1],'LK 0023');assert.equal(controls[6][1],'LK 0023');
 assert.deepEqual(controls.slice(5).map(r=>r[12].value),[1,2,3]);
 assert.equal(statementCode('LKS',68),'LKS 0068');assert.equal(statementCode('LKA',68,true),'LKA 9068');
 assert.equal(statementCode('LKS',1234,true),'LKS 91234');
});

test('spot statement ID linkage preserves pricing and survives repeated BASE refresh',async()=>{
 const {applyCustomerIdWorkbook}=await import('./customer-id-workbook.mjs'),e=new TextEncoder(),d=new TextDecoder();
 const c=(ref,v)=>`<c r="${ref}" t="inlineStr"><is><t>${v}</t></is></c>`;
 const pricing='<c r="N6"><f>C6*D6</f><v>4</v></c>';
 const files={
  'xl/workbook.xml':e.encode('<workbook><sheets><sheet name="이름(TLxx-xx)" sheetId="1" r:id="r1"/></sheets></workbook>'),
  'xl/_rels/workbook.xml.rels':e.encode('<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>'),
  '[Content_Types].xml':e.encode('<Types></Types>'),
  'xl/worksheets/sheet1.xml':e.encode(`<worksheet><sheetData><row r="1">${c('L1','번호(No.)')}${c('M1','LKTL2026xx-xx')}</row><row r="2">${c('I2','고객명/회사명')}${c('L2','이경희')}</row><row r="4">${c('L4','020 5555 1234')}</row><row r="6">${pricing}</row></sheetData></worksheet>`),
  'xl/vbaProject.bin':new Uint8Array([1,2,3]),
 };
 for(let i=0;i<2;i++){
  const result=applyCustomerIdWorkbook(files,{...context,deliveries:[]},{prefix:'LKTL',base:true});assert.equal(result.spotCount,1);
  const source=d.decode(files['xl/worksheets/sheet1.xml']);assert.ok(source.includes(pricing));assert.match(source,/명세서 고객 ID 연결/);assert.match(source,/LKTL 0023/);
  assert.equal((d.decode(files['xl/workbook.xml']).match(/name="명세서 고객 ID 연결"/g)||[]).length,1);
 }
 assert.deepEqual([...files['xl/vbaProject.bin']],[1,2,3]);
});

test('latest policy inputs refresh without rewriting money or Remark formulas',async()=>{
 const {applyCustomerIdWorkbook}=await import('./customer-id-workbook.mjs');const e=new TextEncoder(),d=new TextDecoder();
 const c=(ref,text)=>`<c r="${ref}" t="inlineStr"><is><t>${text}</t></is></c>`;
 const files={
  'xl/workbook.xml':e.encode('<workbook><sheets><sheet name="Row data" sheetId="1" r:id="r1"/><sheet name="Remark 및 특이사항" sheetId="2" r:id="r2"/></sheets></workbook>'),
  'xl/_rels/workbook.xml.rels':e.encode('<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/><Relationship Id="r2" Target="worksheets/sheet2.xml"/></Relationships>'),
  '[Content_Types].xml':e.encode('<Types></Types>'),
  'xl/worksheets/sheet1.xml':e.encode(`<worksheet><sheetData><row r="7">${c('H7','기업 할인 고객 리스트')}</row><row r="8">${c('H8','이름')}${c('K8','전화번호')}${c('L8','할인율')}</row><row r="9">${c('H9','테스트 고객')}${c('K9','02055551234')}<c r="L9"><v>0.1</v></c><c r="M9"><f>SUM(A1:A5)</f><v>99</v></c></row><row r="10">${c('H10','')}</row></sheetData></worksheet>`),
  'xl/worksheets/sheet2.xml':e.encode(`<worksheet><sheetData><row r="3">${c('A3','1')}${c('B3','테스트 고객')}${c('C3','02055551234')}${c('D3','기존 메모')}<c r="E3"><f>B3&amp;C3</f><v>unchanged</v></c></row></sheetData></worksheet>`),
  'xl/vbaProject.bin':new Uint8Array([1,2,3]),
 };
 applyCustomerIdWorkbook(files,{...context,deliveries:[],discounts:[{id:1,customer_name:'테스트 고객',phone:'02055551234',discount_percent:.2,special_discount_percent:0,group_name:'기업 할인',active:true}],shares:[{id:2,source_no:1,customer_name:'테스트 고객',phone:'02055551234',content:'최신 메모',active:true}]},{prefix:'LKS',base:true});
 const prices=d.decode(files['xl/worksheets/sheet1.xml']),remarks=d.decode(files['xl/worksheets/sheet2.xml']);
 assert.match(prices,/<c r="L9"><v>0.2<\/v>/);assert.match(prices,/<f>SUM\(A1:A5\)<\/f><v>99<\/v>/);
 assert.match(remarks,/최신 메모/);assert.match(remarks,/<f>B3&amp;C3<\/f><v>unchanged<\/v>/);assert.deepEqual([...files['xl/vbaProject.bin']],[1,2,3]);
});

test('recovered customers keep confirmation order independently of customer IDs and bill text',()=>{
 const shipments=[{customer_no:23,consignee_name:'수취인 불명 / 이경희',consignee_phone:customer.phone,receipt_number:'LKS 75',recipient_recovered_order:101},{customer_no:2,consignee_name:'수취인 불명 / 가나다',consignee_phone:'02055550002',receipt_number:'LKS 76',recipient_recovered_order:102}];
 const tables=makeIdentityTables({...context,numberingMode:'legacy'},{prefix:'LKS',shipments});
 assert.deepEqual(tables.controls.slice(5).map(r=>r[7].value),['LKS 75','LKS 76']);
 assert.deepEqual(tables.controls.slice(5).map(r=>r[13]),[101,102]);
 assert.match(tables.controls[5][12].formula,/COUNTIF/);
 const f=identityCargoFormulas(6,1005,800,700,900,'LKS');assert.match(f.BJ,/14,FALSE/);assert.doesNotMatch(f.N,/BJ/);assert.match(f.Z,/수취인불명/);
});


test('offline allocation is separate from canonical ID matching and receipt controls',async()=>{
 const {provisionalCustomerRows}=await import('./customer-id-workbook.mjs');
 const rows=provisionalCustomerRows('물품 입고 내역',10,10,[3,3,7,0,10000,9]);
 assert.deepEqual(rows.slice(5).map(r=>r[7]),[3,7,9,'','']);
 const f=identityCargoFormulas(6,10,10,10,10,'LKS');
 assert.match(f.N,/\(임시\)/);assert.match(f.BK,/신규 고객 ID/);
 assert.doesNotMatch(f.BC,/신규 고객 ID|BK/);assert.doesNotMatch(f.BE,/BK/);
 assert.match(rows[5][0].formula,/COUNTIF\('고객 ID'/);
 assert.match(rows[5][6].formula,/업로드 후 DB 확정/);
 const ambiguous=makeIdentityTables({...context,customers:[customer,{...customer,id:'b',customer_no:99}]},{prefix:'LKS'});
 assert.equal(ambiguous.ids.find(r=>r[0]==='이경희|p02055551234')[3],0);
});

test('a saved discount contact edit updates its registered row even when the chart is full',async()=>{
 const {applyCustomerIdWorkbook}=await import('./customer-id-workbook.mjs'),e=new TextEncoder(),d=new TextDecoder();
 const c=(r,v)=>`<c r="${r}" t="inlineStr"><is><t>${v}</t></is></c>`;
 const files={'[Content_Types].xml':e.encode('<Types/>'),'xl/workbook.xml':e.encode('<workbook><sheets><sheet name="Row data" sheetId="1" r:id="r1"/></sheets></workbook>'),'xl/_rels/workbook.xml.rels':e.encode('<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>'),'xl/worksheets/sheet1.xml':e.encode(`<worksheet><sheetData><row r="7">${c('H7','기업 할인 고객 리스트')}</row><row r="8">${c('H8','이름')}${c('J8','회사명')}${c('K8','전화번호')}${c('L8','할인율')}</row><row r="9">${c('H9','Old member')}${c('J9','Old company')}${c('K9','02011112222 / 02033334444')}<c r="L9" s="0"><v>0.1</v></c><c r="AM9"><f>L9</f><v>0.1</v></c></row></sheetData></worksheet>`)};
 applyCustomerIdWorkbook(files,{customers:[],aliases:[],deliveries:[],discounts:[{id:41,excel_source_row:9,customer_name:'New member',company_name:'',phone:'0205555666602077778888',phone_display:'020-5555-6666 / 020 7777 8888',discount_percent:.2,special_discount_percent:0,group_name:'기업 할인',active:true}]},{base:true});
 const xml=d.decode(files['xl/worksheets/sheet1.xml']);assert.match(xml,/New member/);assert.match(xml,/020-5555-6666 \/ 020 7777 8888/);assert.doesNotMatch(xml,/Old member|Old company|02011112222/);assert.match(xml,/<c r="L9" s="0"><v>0.2<\/v>/);assert.match(xml,/<c r="AM9"><f>L9<\/f><v>0.1<\/v>/);
});

function deliveryCase(name,receiver,{fields={},aliases=[],decision=null}={}){
 const phone='02000000001',name_key=name.toLowerCase().replace(/\s/g,'');
 const person={id:'sample',customer_no:4321,name,name_key,phone,phone_key:phone};
 const destination={id:801,customer_name:'Sample Depot',alternate_name:receiver,company_name:'',
  phone:'02000000002',delivery_type:'province',source_row:8,fingerprint:'current',...fields};
 const reviews=decision?[{name_key,phone_key:phone,delivery_profile_id:801,profile_fingerprint:'current',...decision}]:[];
 const {ids,delivery}=makeIdentityTables({customers:[person],deliveries:[destination],aliases,reviews},
  {prefix:'LKS',deliveryRefs:new Map([[801,'L|8']]),shipments:[{customer_no:4321,consignee_name:name,consignee_phone:phone}]});
 const key=name_key+'|p'+phone;
 assert.equal(ids.find(r=>r[0]===key)[3],4321);
 const row=delivery.find(r=>r[0]===key);
 return {reference:row[1].value,status:row[3].value,candidates:row[8]};
}
const ordinary={reference:'',status:'일반',candidates:''};
const pending={reference:'',status:'확인 필요',candidates:'|801|'};
const resolved={reference:'L|8',status:'확정',candidates:'|801|'};

test('incidental substrings never create a delivery candidate for a registered customer',()=>{
 for(const [input,receiver] of [['Marina Vale','Ma'],['Marina Vale','rina'],['Marina Vale','Vale'],
  ['Mira','Mirabelle'],['해솔빛','해솔'],['Mira','Mira-West'],['Mira','X / Mirabel']]){
  assert.deepEqual(deliveryCase(input,receiver),ordinary,JSON.stringify([input,receiver]));
 }
});

test('only a complete delimited name meeting the minimum length is offered for review',()=>{
 for(const separator of ['/',',',';','|','\r','\n','\r\n']){
  const list=['Other','Mira','Third'].join(' '+separator+' ');
  assert.deepEqual(deliveryCase('MIRA',list),pending,JSON.stringify(separator));
  assert.deepEqual(deliveryCase(list,'Mira'),pending,JSON.stringify(separator));
 }
 assert.deepEqual(deliveryCase('해솔','가온 / 해솔'),pending);
 assert.deepEqual(deliveryCase('해','가온 / 해'),ordinary);
 assert.deepEqual(deliveryCase('Mia','Other / Mia'),ordinary);
});

test('numeric variants require one plain name with the same complete, sufficiently long stem',()=>{
 for(const [input,receiver] of [['Mira 12','Mira'],['Mira','Mira12'],['해솔','해솔2']]){
  assert.deepEqual(deliveryCase(input,receiver),pending,JSON.stringify([input,receiver]));
 }
 for(const [input,receiver] of [['Mira1','Mira12'],['Mira1','Mira2'],['Mi1ra','Mira'],['Mia1','Mia'],['해1','해']]){
  assert.deepEqual(deliveryCase(input,receiver),ordinary,JSON.stringify([input,receiver]));
 }
});

test('even short exact names and shared complete numbers still warrant review',()=>{
 assert.deepEqual(deliveryCase('Ma','Ma'),pending);
 const fields={phone_display:'020 0000 0002 / +856 20 0000 0001'};
 assert.deepEqual(deliveryCase('Mira','Other / Mira',{fields}),pending);
 assert.deepEqual(deliveryCase('Mira','Mira2',{fields}),pending);
 assert.deepEqual(deliveryCase('Marina Vale','Other',{fields}),pending);
 assert.deepEqual(deliveryCase('Marina Vale','Other',{fields:{phone_display:'02000000002 / 03000000001'}}),ordinary);
});

test('registered reverse name and alternate number identify one destination without changing billing ID',()=>{
 const fields={customer_name:'Vale Marina'};
 const aliases=[{customer_registry_id:'sample',name_key:'valemarina',phone_key:'02000000002'}];
 assert.deepEqual(deliveryCase('Marina Vale','',{fields,aliases}),resolved);
 assert.deepEqual(deliveryCase('Marina Vale','',{fields}),ordinary);
});

test('only current fingerprint decisions override the review rules',()=>{
 assert.deepEqual(deliveryCase('Marina Vale','Ma',{decision:{approved:true}}),resolved);
 assert.deepEqual(deliveryCase('Marina Vale','Ma',{decision:{approved:true,profile_fingerprint:'old'}}),ordinary);
 assert.deepEqual(deliveryCase('Mira','Mira / Other',{decision:{approved:false}}),ordinary);
 assert.deepEqual(deliveryCase('Mira','Mira / Other',{decision:{approved:false,profile_fingerprint:'old'}}),pending);
});
