import {baseRuleInventory,isCombinedDeliverySheet} from './base-rule-sections.mjs';
import {deliverySheetIndex} from './shared-delivery-layout.mjs';
import {deliveryNumber} from './shared-delivery-blocks.mjs';
import {styleTables} from './template-style-guard.mjs';

const enc=new TextEncoder(), dec=new TextDecoder();
const combined='시내·지방배송', remarks='Remark 및 특이사항';
const marker='LK_SHARED_BASE_INPUT_V1';
const columns=['No.','이름','지불처','수령인','전화번호','배송업체','배송지','회사명','비고'];
const remarkColumns=['No.','이름','전화번호','내용'];
const text=b=>dec.decode(b);
const col=i=>String.fromCharCode(65+i);
const rowsOf=xml=>[...xml.matchAll(/<row\b[^>]*?\br="(\d+)"[^>]*?(?:\/>|>[\s\S]*?<\/row>)/g)];
const cellsOf=row=>[...row.matchAll(/<c\b[^>]*?\br="([A-Z]+)\d+"[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g)];
const setAttribute=(tag,key,value)=>new RegExp(' '+key+'="[^"]*"').test(tag)
 ? tag.replace(new RegExp(' '+key+'="[^"]*"'),' '+key+'="'+value+'"')
 : tag.replace(/\s*(\/?>)$/,' '+key+'="'+value+'"$1');

// The two clients read the solid yellow carrier/address fill for the selected
// profile. Derive a style from the template's normal font and number format.
// Existing style indices and definitions are never rewritten.
function preferredStyle(files){
 const path='xl/styles.xml';
 let xml=text(files[path]);
 const {fills,cellXfs}=styleTables(xml);
 function append(table,entries,entry){
  const re=new RegExp('<'+table+'\\b[^>]*>[\\s\\S]*?</'+table+'>');
  xml=xml.replace(re,part=>part.replace(/^<[^>]+>/,tag=>setAttribute(tag,'count',entries.length+1)).replace('</'+table+'>',()=>entry+'</'+table+'>'));
  return entries.length;
 }
 let fillId=fills.findIndex(fill=>/patternType="solid"/.test(fill)&&/<fgColor\b[^>]*\brgb="(?:FF)?FFFF00"/i.test(fill));
 if(fillId<0)fillId=append('fills',fills,'<fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/><bgColor indexed="64"/></patternFill></fill>');
 const item=cellXfs[0].replace(/^<xf\b[^>]*>/,tag=>setAttribute(setAttribute(tag,'fillId',fillId),'applyFill',1));
 const index=cellXfs.indexOf(item);
 if(index>=0)return index;
 const newIndex=append('cellXfs',cellXfs,item);
 files[path]=enc.encode(xml);
 return newIndex;
}

function owns(files,path,strings,cellValue,kind){
 if(!path)return false;
 const start=text(files[path]).split('</row>',1)[0];
 const ref=kind==='delivery'?'J1':'E1';
 return cellsOf(start).some(([tag])=>tag.includes('r="'+ref+'"')&&cellValue(tag,strings)===marker);
}

function sheetBody(kind,context){
 if(kind==='remark'){
  return (context.shares??[]).filter(r=>r.active).sort((a,b)=>a.source_no-b.source_no||a.id-b.id)
   .map((r,i)=>({values:[i+1,r.customer_name,r.phone_display||r.phone,r.content]}));
 }
 const items=(context.deliveries??[]).filter(r=>r.active).sort((a,b)=>deliveryNumber(a)-deliveryNumber(b)||a.id-b.id);
 const result=[];
 for(const type of ['province','city']){
  if(type==='city')result.push({values:['시내배송 고객 목록']},{values:columns});
  for(const r of items.filter(row=>row.delivery_type===type)){
   result.push({values:[deliveryNumber(r),r.customer_name,r.paid_by,r.alternate_name,r.phone_display||r.phone,r.local_company,r.destination_address,r.company_name,r.notes],preferred:r.preferred===true});
  }
 }
 return result;
}

function emptySheet(kind,cell){
 const delivery=kind==='delivery';
 const widths=delivery?[10,32,20,30,36,20,68,20,40]:[10,32,36,66];
 const labels=delivery?columns:remarkColumns;
 const end=widths.length;
 const info=[
  [delivery?'공통 지방·시내 배송지':'Remark 및 특이사항'],
  ['BASE에서 수정하고 승인하면 다른 운송 경로에도 반영됩니다.'],
  [delivery?'새 배송지는 해당 구간에 새 번호로 입력하세요.':'항차별 비고는 해당 항차 파일에 입력하세요.'],
  [delivery?'지방배송 고객 목록':'명세서 선공유 고객 목록'],
  labels
 ];
 const header=info.map((values,i)=>'<row r="'+(i+1)+'">'+values.map((v,j)=>cell(col(j)+(i+1),v)).join('')+(i===0?cell(col(end)+'1',marker):'')+'</row>').join('');
 const cols=widths.map((width,i)=>'<col min="'+(i+1)+'" max="'+(i+1)+'" width="'+width+'" customWidth="1"/>').join('')+'<col min="'+(end+1)+'" max="'+(end+1)+'" hidden="1"/>';
 return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="A1:'+col(end)+'5"/><sheetViews><sheetView workbookViewId="0"><pane ySplit="5" topLeftCell="A6" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight="18"/><cols>'+cols+'</cols><sheetData>'+header+'</sheetData></worksheet>';
}

function updateManagedSheet(files,path,kind,context,cell){
 const original=files[path]?text(files[path]):emptySheet(kind,cell);
 const body=sheetBody(kind,context);
 const yellow=body.some(r=>r.preferred)?preferredStyle(files):0;
 let lastRow=5;
 const totalCols=kind==='delivery'?columns.length:remarkColumns.length;
 const result=original.replace(/(<sheetData\b[^>]*>)([\s\S]*?)(<\/sheetData>)/,(all,open,data,close)=>{
  const old=rowsOf(data),header=old.filter(r=>Number(r[1])<=5).map(r=>r[0]).join('');
  const oldRows=new Map(old.filter(r=>Number(r[1])>5).map(r=>[Number(r[1]),r[0]]));
  const numbers=new Set([...oldRows.keys(),...body.map((_,i)=>i+6)]),rows=[];
  for(const n of [...numbers].sort((a,b)=>a-b)){
   const previous=oldRows.get(n)||'', values=body[n-6]?.values||[], cells=new Map(cellsOf(previous).map(([tag,c])=>[c,tag]));
   const keep=[...cells].filter(([c])=>c.length>1||c>col(totalCols-1)).map(([,tag])=>tag);
   if(!values.length&&!keep.length)continue;
   let start=previous.match(/^<row\b[^>]*>/)?.[0]||'<row r="'+n+'">';
   start=start.replace(/\s+spans="[^"]*"/,'').replace(/\s*\/>$/,'>');
   rows.push(start+values.map((v,i)=>{
    const id=cells.get(col(i))?.match(/\bs="(\d+)"/)?.[1];
    const style=kind==='delivery' && (i===5||i===6)?(body[n-6]?.preferred?String(yellow):''):id;
    return cell(col(i)+n,v??'',style);
   }).join('')+keep.join('')+'</row>');
   lastRow=n;
  }
  return open+header+rows.join('')+close;
 }).replace(/(<dimension\b[^>]*\bref="[^":]+:[A-Z]+)\d+"/,(_,head)=>head+lastRow+'"');
 if(!files[path]||result!==original)files[path]=enc.encode(result);
}

// Only add operator input forms to a BASE. Authored sheets and historical
// voyage workbooks retain their existing layout. A marker in a hidden cell
// identifies the generated forms even after a normal Excel save.
export function writeSharedBaseInputs(files,context,{base,ensureSheetPart,cell,cellValue,strings}){
 const sheets=deliverySheetIndex(files);
 const paths={};
 for(const [kind,name] of [['delivery',combined],['remark',remarks]]){
  const path=sheets.find(s=>s.name===name)?.path;
  if(owns(files,path,strings,cellValue,kind))paths[kind]=path;
 }
 if(!base)return paths;
 // The original split Remark writer fills B:D beginning at row 3. Never
 // apply it to another user-authored form that happened to reuse its name.
 const originalRemark=sheets.find(s=>s.name===remarks||s.name==='명세서 선공유');
 if(originalRemark&&!paths.remark&&Array.isArray(context.shares)){
  const rows=rowsOf(text(files[originalRemark.path]));
  const fieldsAt=n=>new Map(cellsOf(rows.find(r=>Number(r[1])===n)?.[0]||'').map(([tag,c])=>[c,String(cellValue(tag,strings)).trim()]));
  const fields=new Map([...fieldsAt(2)].map(([c,v])=>[c,v.toLowerCase().replace(/[\s._]/g,'')]));
  const titled=['name','이름','성명','고객명','수령인','customername'].includes(fields.get('B'))&&
   ['tel','phone','전화','전화번호','연락처','phonenumber'].includes(fields.get('C'))&&
   ['content','내용','remark','remarks','비고','메모'].includes(fields.get('D'));
  // The earlier exported form sometimes starts directly with record 1 at A3:D3.
  const record=fieldsAt(3);
  const legacy=!['B','C','D'].some(c=>fields.get(c))&&/^\d+$/.test(record.get('A')||'')&&
   !!record.get('B')&&(record.get('C')||'').replace(/\D/g,'').length>=4&&!!record.get('D');
  if(!titled&&!legacy){
   throw Error('기존 '+originalRemark.name+' 시트의 B2 고객명, C2 연락처, D2 내용 제목을 확인해 주세요.');
  }
 }
 const kinds=new Set(baseRuleInventory(files).sections);
 function newPart(name){
  if(sheets.some(s=>s.name.normalize('NFC').toLowerCase()===name.normalize('NFC').toLowerCase())){
   throw Error('기존 '+name+' 시트의 제목과 입력란을 확인해 주세요.');
  }
  return ensureSheetPart(files,name);
 }
 if(Array.isArray(context.deliveries)){
  if(!paths.delivery&&!kinds.has('province')&&!kinds.has('city')&&!sheets.some(s=>isCombinedDeliverySheet(s.name))){
   paths.delivery=newPart(combined);
  }
  if(paths.delivery)updateManagedSheet(files,paths.delivery,'delivery',context,cell);
 }
 if(Array.isArray(context.shares)){
  if(!paths.remark&&!kinds.has('remark'))paths.remark=newPart(remarks);
  if(paths.remark)updateManagedSheet(files,paths.remark,'remark',context,cell);
 }
 return paths;
}
