import assert from 'node:assert/strict';
import test from 'node:test';
import {baseRuleSections} from '../supabase/functions/export-shipment-excel/base-rule-sections.mjs';

function book(entries) {
 const bytes = text => new TextEncoder().encode(text);
 const files = {};
 files['xl/workbook.xml'] = bytes('<sheets>'+entries.map(([name],i)=>'<sheet name="'+name+'" r:id="r'+i+'"/>').join('')+'</sheets>');
 files['xl/_rels/workbook.xml.rels'] = bytes('<Relationships>'+entries.map((_,i)=>'<Relationship Id="r'+i+'" Target="worksheets/sheet'+i+'.xml"/>').join('')+'</Relationships>');
 entries.forEach(([,xml],i)=>files['xl/worksheets/sheet'+i+'.xml']=bytes(xml));
 return files;
}
test('BASE participation is per authored section, independent of the route name',()=>{
 assert.deepEqual(baseRuleSections(book([['배송 매칭 확인','지방배송고객'],['Row data','시내배송고객']])),[]);
 assert.deepEqual(baseRuleSections(book([['지방배송',''],['Remark 및 특이사항','']])),['province','remark']);
 const combined=book([['시내·지방 배송','<c t="s"><v>0</v></c><c><is><t>명세서 선공유 고객</t></is></c>']]);
 combined['xl/sharedStrings.xml']=new TextEncoder().encode('<sst><si><t>시내 배송 고객</t></si></sst>');
 assert.deepEqual(baseRuleSections(combined),['city','remark']);
});
