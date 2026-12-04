// Use a clean single-sheet package for both the uploaded layout and the fallback.
import {projectCargoSheet} from './source-layout.mjs';
import {templateBase64} from './template.mjs';
import {validateWorkbookPackage} from '../export-shipment-excel/workbook-package.mjs';
export const cargoFields=['id','box_number','invoice_number','sender_name','consignee_name','consignee_phone','contents','package_type','quantity','weight_kg','length_cm','width_cm','height_cm','receipt_number','unloading_zone','notes','received_at'];
const headers={
 ko:['No.','화물번호','송장번호','보내는 분','수취인','연락처','품목','포장','수량','중량 (kg)','길이 (cm)','너비 (cm)','높이 (cm)','No. Bill','구획','비고','입고일'],
 en:['No.','Box No.','Invoice No.','Sender','Consignee','Phone','Contents','Package','Quantity','Weight (kg)','Length (cm)','Width (cm)','Height (cm)','No. Bill','Zone','Remark','Received'],
 lo:['No.','ເລກສິນຄ້າ','ເລກໃບສົ່ງ','ຜູ້ສົ່ງ','ຜູ້ຮັບ','ເບີໂທ','ລາຍການ','ຫີບຫໍ່','ຈຳນວນ','ນ້ຳໜັກ (kg)','ຍາວ (cm)','ກວ້າງ (cm)','ສູງ (cm)','No. Bill','ເຂດ','ໝາຍເຫດ','ວັນຮັບ']
};
const xml=v=>String(v).replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]/g,'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
function fieldValue(row,key,date1904=false){
 const value=row[key];if(value==null||value==='')return null;
 if(['quantity','weight_kg','length_cm','width_cm','height_cm'].includes(key)){
  const n=Number(value);return Number.isFinite(n)?n:String(value);
 }
 if(key==='received_at'){
  const date=String(value).match(/^\d{4}-\d{2}-\d{2}/)?.[0],ms=date?Date.parse(date+'T00:00:00Z'):NaN;
  if(Number.isFinite(ms))return ms/86400000+(date1904?24107:25569);
 }
 return String(value);
}
function orderedShipments(rows){
 const collator=new Intl.Collator('en',{numeric:true,sensitivity:'base'});
 return [...rows].sort((a,b)=>collator.compare(String(a.box_number||''),String(b.box_number||''))||Number(a.id)-Number(b.id));
}
export function cargoMatrix(rows){
 return orderedShipments(rows).map((r,i)=>cargoFields.map((key,col)=>col===0?i+1:fieldValue(r,key)));
}
// Without an uploaded intake form, keep gaps in ordinary numbered boxes. A
// compound or manually entered identifier still gets its own row. Missing slots
// use sparse Excel row coordinates, so the file size grows only with real cargo.
function numberedPositions(matrix){
 let at=5,previousPrefix=null,previousNumber=0;
 return matrix.map((values,i)=>{
  const id=String(values[1]??'').trim().toUpperCase();
  const m=/^([A-Z][A-Z0-9]*[-/]|[A-Z]*)(\d{1,5})(?:\s*\(\d+\))?$/.exec(id);
  if(!m){previousPrefix=null;previousNumber=0;return ++at;}
  const n=Number(m[2]),previous=previousPrefix===m[1]?previousNumber:0;
  // Reserve enough remaining rows for all actual records even at the Excel limit.
  const step=Math.max(1,n-previous),remaining=matrix.length-1-i;
  at+=at+step+remaining<=1048576?step:1;previousPrefix=m[1];previousNumber=n;
  return at;
 });
}
export function buildCargoWorkbookResult(rows,meta,zip,sourceBytes=null){
 const {route,year,voyage,language='ko'}=meta;
 const files=zip.unzipSync(Uint8Array.from(atob(templateBase64),c=>c.charCodeAt(0))),decoder=new TextDecoder(),encoder=new TextEncoder();
 if(sourceBytes){
  const localized=Object.fromEntries(cargoFields.map((f,i)=>[i===0?'ordinal':f,(headers[language]||headers.ko)[i]]));
  if(projectCargoSheet(files,sourceBytes,rows,meta,zip,fieldValue,localized)){
   validateWorkbookPackage(files);return {bytes:zip.zipSync(files,{level:6}),layoutSource:meta.layoutSource};
  }
  if(meta.layoutSource==='voyage')throw Error('등록된 항차 원본에서 물품 입고 내역 시트를 찾을 수 없습니다.');
 }
 const name='xl/worksheets/sheet1.xml',source=decoder.decode(files[name]);
 const sample=source.match(/<x:row\b[^>]*r="6"[^>]*>[\s\S]*?<\/x:row>/)?.[0]||'';
 const styles=Array.from({length:17},(_,i)=>sample.match(new RegExp('<x:c\\b[^>]*r="'+String.fromCharCode(65+i)+'6"[^>]*s="(\\d+)"'))?.[1]||'1');
 const cell=(value,col,row,style)=>{const ref=String.fromCharCode(65+col)+row,attr=`r="${ref}" s="${style}"`;return value==null?`<x:c ${attr}/>`:typeof value==='number'?`<x:c ${attr}><x:v>${value}</x:v></x:c>`:`<x:c ${attr} t="inlineStr"><x:is><x:t xml:space="preserve">${xml(value)}</x:t></x:is></x:c>`;};
 const matrix=cargoMatrix(rows),label=language==='ko'?'입고 내역':language==='lo'?'ລາຍການຮັບສິນຄ້າ':'Cargo list';
 let data=`<x:row r="1">${cell('LK Group · '+label,0,1,2)}</x:row><x:row r="3">${cell(`${route} · ${year} · V${voyage}`,0,3,1)}</x:row><x:row r="5" ht="36" customHeight="1">${(headers[language]||headers.ko).map((v,c)=>cell(v,c,5,6)).join('')}</x:row>`;
 const positions=numberedPositions(matrix);
 data+=matrix.map((values,i)=>{
  const n=positions[i];values[0]=n-5;
  return `<x:row r="${n}" ht="26" customHeight="1">${values.map((v,c)=>cell(v,c,n,styles[c])).join('')}</x:row>`;
 }).join('');
 files[name]=encoder.encode(source.replace(/<x:dimension\b[^>]*\/>/,'<x:dimension ref="A1:Q'+(positions.at(-1)||5)+'"/>').replace(/<x:sheetData>[\s\S]*?<\/x:sheetData>/,()=>`<x:sheetData>${data}</x:sheetData>`));
 validateWorkbookPackage(files);
 return {bytes:zip.zipSync(files,{level:6}),layoutSource:'numbered'};
}
export function buildCargoWorkbook(rows,meta,zip,sourceBytes=null){
 return buildCargoWorkbookResult(rows,meta,zip,sourceBytes).bytes;
}

