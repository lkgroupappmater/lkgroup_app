import assert from 'node:assert/strict';
import test from 'node:test';
import {normalizeExcelSharedFormulas} from './excel-shared-compatibility.mjs';
import {validateWorkbookFormulas} from './workbook-integrity.mjs';
import {canReadBaseForExport} from './validated-base.mjs';

const enc=new TextEncoder(),dec=new TextDecoder();
const sheet='xl/worksheets/sheet19.xml';
const cell=(r,formula,extra='')=>'<c r="'+r+'" s="2">'+formula+'<v>7</v>'+extra+'</c>';
const master=(r,id,range,formula)=>cell(r,'<f t="shared" ref="'+range+'" si="'+id+'">'+formula+'</f>');
const follower=(r,id)=>cell(r,'<f t="shared" si="'+id+'"/>');
const parts=(rows)=>({[sheet]:enc.encode('<worksheet><sheetData>'+rows+'</sheetData></worksheet>'),'xl/vbaProject.bin':Uint8Array.of(2,4,7)});
const run=(rows)=>{const f=parts(rows);const result=normalizeExcelSharedFormulas(f);return [dec.decode(f[sheet]),result,f];};

test('cross-sheet and calculated ranges become individual formulas without changing caches, XML or safe shared formulas',()=>{
 const guarded='IF(OR($A4=&quot;&quot;,G$3&gt;$F4),&quot;&quot;,IFERROR(VLOOKUP($A4&amp;&quot;_&quot;&amp;G$3,\'Cargo\'!$A$5:$O$1005,2,0),&quot;&quot;))';
 const dynamic='SUM($A$1:INDEX($A$1:$A$10,A4))';
 const safe=master('X4',5,'X4:X5','IF(A4=&quot;quote ! :INDEX(A4)&quot;,0,1)');
 const array=cell('Z4','<f t="array" ref="Z4">SUM(A4:B4)</f>');
 const rows='<row r="4">'+master('G4',3,'G4:H5',guarded)+follower('H4',3)+master('M4',4,'M4:M5',dynamic)+safe+array+'</row><row r="5">'+follower('G5',3)+follower('H5',3)+follower('M5',4)+follower('X5',5)+'</row>';
 const [xml,result,f]=run(rows);
 assert.deepEqual(result,{version:1,expanded_groups:2,expanded_cells:6});
 assert.match(xml,/<c r="H5" s="2"><f>IF\(OR\(\$A5="",H\$3&gt;\$F5\),"",IFERROR\(VLOOKUP\(\$A5&amp;"_"&amp;H\$3,'Cargo'!\$A\$5:\$O\$1005,2,0\),""\)\)<\/f><v>7<\/v>/);
 assert(xml.includes('SUM($A$1:INDEX($A$1:$A$10,A5))'));
 assert(xml.includes(safe)&&xml.includes(array)&&xml.includes(follower('X5',5)));
 assert.equal(validateWorkbookFormulas(f).shared_group_count,1);
 const before=f[sheet];assert.equal(normalizeExcelSharedFormulas(f).expanded_groups,0);assert.strictEqual(f[sheet],before);
 assert.deepEqual(f['xl/vbaProject.bin'],Uint8Array.of(2,4,7));
});
test('sheet names, strings, whole axes, absolute references, functions and inactive cells translate accurately',()=>{
 const mat='SUM(\'A1 sheet\'!A:A,\'B2\'!1:1,AA1:BB2!A1,Other!$B:C,Other!$2:3,A1,$B1,C$1,LOG10(A1),&quot;A1!1:1&quot;)';
 const [out]=run('<row r="1">'+master('A1',1,'A1:B2',mat)+'</row><row r="2">'+cell('A2','<f>19</f>')+follower('B2',1)+'</row>');
 assert(out.includes('SUM(\'A1 sheet\'!B:B,\'B2\'!2:2,AA1:BB2!B2,Other!$B:D,Other!$2:4,B2,$B2,D$1,LOG10(B2),"A1!1:1")'));
 assert(out.includes(cell('A2','<f>19</f>')));
});
test('invalid covered cells and ambiguous masters fail before a package can be published',()=>{
 assert.throws(()=>run(master('G4',7,'G4:G5',"'Cargo'!A1")+follower('G6',7)),/outside/);
 assert.throws(()=>run(master('G4',7,'G4:G5',"'Cargo'!A1")+master('G5',7,'G5:G6',"'Cargo'!A2")),/master/);
});
test('cached format migration requires a previously validated and completed revision, including under the worker lease',()=>{
 const t={storage_path:'base/route/source.xlsx',policy_summary:{automation_version:'v',validated_source_revision:3,integrity:{stored_download_verified:true,shared_formula_errors:0,freight_notices:{deadline_cells:0}}}};
 const s={status:'ready',completed_revision:3,revision:3};const allowed=(sync,worker)=>canReadBaseForExport(t,sync,'v','2027-01',worker,1);
 assert(allowed(s,false)&&allowed({...s,status:'running'},true));assert(!allowed({...s,status:'error'},true));
 assert(!allowed({...s,revision:4},false)&&!allowed({...s,status:'running',revision:4},true));
 t.policy_summary.integrity.excel_shared_formula_compatibility={version:1};
 assert(allowed(s,false));assert(!allowed(s,true)&&!allowed({...s,status:'running'},true));
});
test('identity preparation writes individual Excel formulas for pending suggestions and the review color',async()=>{
 const {applyCustomerIdWorkbook}=await import('./customer-id-workbook.mjs');
 const cargo='xl/worksheets/sheet3.xml';
 for(const base of [false,true]){
  const files={
   'xl/workbook.xml':enc.encode('<workbook><sheets><sheet name="물품 입고 내역" sheetId="3" r:id="r3"/></sheets></workbook>'),
   'xl/_rels/workbook.xml.rels':enc.encode('<Relationships><Relationship Id="r3" Target="worksheets/sheet3.xml"/></Relationships>'),
   '[Content_Types].xml':enc.encode('<Types></Types>'),
   [cargo]:enc.encode('<worksheet><sheetData><row r="5"><c r="B5"/></row><row r="6"><c r="B6"/><c r="N6"/></row><row r="7"><c r="N7"/></row></sheetData></worksheet>'),
  };
  applyCustomerIdWorkbook(files,{customers:[],deliveries:[],discounts:[]},{base,preserveSharedMasters:false});
  const xml=dec.decode(files[cargo]);
  for(const r of [6,7])for(const c of ['BN','BO'])assert.match(xml,new RegExp('<c r="'+c+r+'"[^>]*><f>[^<]+</f><v>'));
 }
});
