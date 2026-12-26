import test from 'node:test';
import assert from 'node:assert/strict';
import {attachCustomerChoices} from '../functions/export-shipment-excel/customer-validation.mjs';

const wb='xl/workbook.xml', path='xl/worksheets/sheet1.xml', spotPath='xl/worksheets/sheet2.xml';
const main=[{path,nameRef:'E6:E1005',phoneRef:'F6:F1005',row:null}];
const bytes=s=>new TextEncoder().encode(s), txt=b=>new TextDecoder().decode(b);
const sheetData='<sheetData><row r="6"><c r="F6" s="12" t="inlineStr"><is><t>01001234567</t></is></c></row></sheetData>';
function mock(names='',rules='',suffix='<pageMargins/><drawing/>') {
  return {
    [wb]:bytes('<workbook><sheets><sheet name="물품 입고 내역"/><sheet name="신규 고객 ID"/></sheets><externalReferences/>'+names+'<calcPr calcId="2018"/></workbook>'),
    [path]:bytes('<worksheet>'+sheetData+'<conditionalFormatting sqref="A6"><cfRule><extLst/></cfRule></conditionalFormatting>'+rules+suffix+'</worksheet>'),
    'xl/styles.xml':bytes('<styles/>'),
    'xl/worksheets/sheet9.xml':bytes('<worksheet><sheetData/></worksheet>')
  };
}
test('bounded workbook names, dynamic INDEX, input prompts, preserved styles and direct-child order',()=>{
  const files=mock(), old={...files};
  assert.equal(attachCustomerChoices(files,main,1005),2);
  const book=txt(files[wb]), sheet=txt(files[path]);
  assert.ok(book.includes('<externalReferences/><definedNames>'));
  assert.ok(book.includes('</definedNames><calcPr calcId="2018"/>'));
  for (const [name,c,ref] of [['LKCSNames','I','E6:E1005'],['LKCSPhones','J','F6:F1005']]) {
    assert.ok(book.includes('name="'+name+'"'));
    assert.ok(book.includes("'신규 고객 ID'!$"+c+'$6:$'+c+'$1005'));
    assert.ok(sheet.includes('sqref="'+ref+'"><formula1>INDEX('+name+',ROW()-5)</formula1>'));
  }
  assert.ok(sheet.includes('</conditionalFormatting><dataValidations count="2">'));
  assert.ok(sheet.includes('</dataValidations><pageMargins/>'));
  assert.equal(sheet.match(/showErrorMessage="0"/g).length,2);
  assert.equal(sheet.match(/showDropDown="0"/g).length,2);
  assert.match(sheet,/붙여넣기.*신규 고객 ID.*I·J열.*지불처.*공용 번호/);
  assert.ok(sheet.includes(sheetData));
  assert.equal(files['xl/styles.xml'],old['xl/styles.xml']);
  assert.equal(files['xl/worksheets/sheet9.xml'],old['xl/worksheets/sheet9.xml']);
  const once={...files};
  assert.equal(attachCustomerChoices(files,main,1005),0);
  for(const k of Object.keys(files))assert.equal(files[k],once[k]);
});

test('spot cells use a fixed offset across sheets, reuse names, and never duplicate rules',()=>{
  const files=mock('<definedNames/>','<dataValidations count="0" disablePrompts="1"/>');
  files[spotPath]=bytes('<worksheet><sheetData/></worksheet>');
  const spot={path,nameRef:'L2',phoneRef:'L4',row:6}, other={...spot,path:spotPath,row:9};
  assert.equal(attachCustomerChoices(files,[spot,spot],9),2);
  assert.ok(txt(files[path]).includes('<dataValidations count="2" disablePrompts="1">'));
  assert.ok(txt(files[path]).includes('sqref="L2"><formula1>INDEX(LKCSNames,1)</formula1>'));
  assert.ok(txt(files[path]).includes('sqref="L4"><formula1>INDEX(LKCSPhones,1)</formula1>'));
  const original=files[wb];
  assert.equal(attachCustomerChoices(files,[spot,other],9),2);
  assert.equal(files[wb],original);
  assert.match(txt(files[spotPath]),/INDEX\(LKCSPhones,4\)/);
  assert.ok(txt(files[spotPath]).endsWith('</dataValidations></worksheet>'));
  assert.equal(attachCustomerChoices(files,[spot,other],9),0);
});

test('existing global and local workbook names are never shadowed or overwritten',()=>{
  const userNames='<definedName name="lkcsnames">user_name</definedName><definedName name="LKCSNames_2" localSheetId="1">my_range</definedName><definedName name="LKCSPhones" localSheetId="0"/>';
  const files=mock('<definedNames>'+userNames+'</definedNames>');
  assert.equal(attachCustomerChoices(files,main,1005),2);
  assert.ok(txt(files[wb]).includes(userNames));
  assert.ok(txt(files[path]).includes('INDEX(LKCSNames_3,ROW()-5)'));
  assert.ok(txt(files[path]).includes('INDEX(LKCSPhones_2,ROW()-5)'));
});

test('existing validations with intersecting rectangles or multiple references block only that mapping',()=>{
  const existing='<dataValidation type="whole" sqref="A1 B2:D8&#x20;$D$12:$E$18"><formula1>42</formula1></dataValidation><dataValidation sqref="F1:F5"/>';
  const files=mock('','<dataValidations xWindow="0" count="2">'+existing+'</dataValidations>');
  assert.equal(attachCustomerChoices(files,main,1005),1);
  const xml=txt(files[path]);
  assert.ok(xml.includes('<dataValidations xWindow="0" count="3">'+existing));
  assert.ok(xml.includes('INDEX(LKCSPhones,ROW()-5)'));
  assert.ok(!txt(files[wb]).includes('LKCSNames'));
  assert.equal(attachCustomerChoices(files,main,1005),0);
});

test('x14, whole columns and an unknown rule are respected without allocating any names',()=>{
  const ext='<extLst><ext><x14:dataValidations count="1"><x14:dataValidation type="list"><xm:sqref>F8</xm:sqref></x14:dataValidation></x14:dataValidations></ext></extLst>';
  for (const rule of ['<dataValidation sqref="E:E"/>','<dataValidation sqref="8:8"/>','<dataValidation type="whole"/>']) {
    const files=mock('','<dataValidations count="1">'+rule+'</dataValidations>',ext);
    const unchanged={...files};
    assert.equal(attachCustomerChoices(files,main,1005),0);
    assert.equal(files[wb],unchanged[wb]);assert.equal(files[path],unchanged[path]);
  }
});

test('prefixed OOXML, no previous container and x14 extension use distinct namespaces',()=>{
  const files={
    [wb]:bytes('<x:workbook><x:sheets><x:sheet name="신규 고객 ID"/></x:sheets></x:workbook>'),
    [path]:bytes('<s:worksheet><s:sheetData/><s:extLst><s:ext><x14:dataValidations><x14:dataValidation><xm:sqref>F9</xm:sqref></x14:dataValidation></x14:dataValidations></s:ext></s:extLst></s:worksheet>')
  };
  assert.equal(attachCustomerChoices(files,main,1005),1);
  assert.ok(txt(files[wb]).includes('<x:definedNames><x:definedName name="LKCSNames"'));
  assert.ok(txt(files[path]).includes('<s:formula1>INDEX(LKCSNames,ROW()-5)</s:formula1>'));
  assert.ok(txt(files[path]).includes('</s:dataValidations><s:extLst>'));
  assert.equal(attachCustomerChoices(files,main,1005),0);
});

test('invalid mappings or missing sheet never introduce bad name references',()=>{
  for (const files of [{},mock()]) {
    const before={...files};
    assert.equal(attachCustomerChoices(files,main,5),0);
    assert.equal(attachCustomerChoices(files,[{...main[0],row:7},{...main[0],row:5}],6),0);
    assert.equal(attachCustomerChoices(files,[{path,nameRef:'A6" />',phoneRef:'A1'}],6),0);
    assert.deepEqual(files,before);
  }
  const files=mock();
  files[wb]=bytes('<workbook><sheets><sheet name="입고"/></sheets></workbook>');
  assert.equal(attachCustomerChoices(files,main,1005),0);
});
