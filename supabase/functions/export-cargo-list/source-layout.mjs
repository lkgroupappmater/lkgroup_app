// Read only the intake sheet. Source cargo values, shared strings, other sheets,
// macros and external relationships never travel in the single-sheet download.
const decoder = new TextDecoder();
const encoder = new TextEncoder();
const MAX_ROW = 1048576;
const MAX_COL = 16384;
const MAX_XML = 64 * 1024 * 1024;
const nameKey = value => String(value ?? '').toLowerCase().replace(/[\s._(),/·ㆍ-]+/g, '');
const boxKey = value => String(value ?? '').trim().toUpperCase();
const numberedBox = /^(?:[A-Z]{0,12}[- ]?)?\d+(?:[-/.]\d+|\s*\(\d+\))*$/i;
const isFooter = value => /^(?:총\s*(?:물량|수량|중량|합계)|합포장\s*(?:물량|개수|수량)|최종\s*실제|합계|총계|소계|(?:grand\s+|sub\s*)?total\b)/i.test(value);
const aliases = {
 box_number:['ເລກສິນຄ້າ','화물번호','박스번호','박스No','Box No','Box number','Cargo No'],
 invoice_number:['ເລກໃບສົ່ງ','송장번호','운송장번호','invoice','invoice no','tracking number'],
 sender_name:['ຜູ້ສົ່ງ','발신인','특이사항','발송인','보내는 분','송하인','sender'],
 consignee_name:['ຜູ້ຮັບ','수신인','수령인','수취인','라오스 수령인','recipient','consignee'],
 consignee_phone:['ເບີໂທ','전화번호','연락처','라오스 수령인 연락처','phone','phone number'],
 contents:['ລາຍການ','내용물','품목','품명','contents'],package_type:['ຫີບຫໍ່','포장형태','포장','package'],
 quantity:['ຈຳນວນ','수량','qty','quantity'],weight_kg:['ນ້ຳໜັກ (kg)','중량(kgs)','중량(kg)','중량','weight kg','weight'],
 length_cm:['ຍາວ (cm)','L','길이','길이(cm)','length (cm)'],width_cm:['ກວ້າງ (cm)','W','너비','너비(cm)','width (cm)'],
 height_cm:['ສູງ (cm)','H','높이','높이(cm)','height (cm)'],receipt_number:['영수번호','receipt','No. Bill'],
 unloading_zone:['ເຂດ','구획','zone'],notes:['ໝາຍເຫດ','비고','remark','remarks'],received_at:['ວັນຮັບ','접수일','입고일','received','received date']
};
const fields = new Map(Object.entries(aliases).flatMap(([key,names]) => [key,...names].map(n => [nameKey(n),key])));
const decode = s => String(s ?? '').replace(/&(amp|lt|gt|quot|apos|#x[\da-f]+|#\d+);/gi, (_,v) => {
 if(v[0]!=='#')return {amp:'&',lt:'<',gt:'>',quot:'"',apos:"'"}[v];
 const cp=v[1]==='x'?parseInt(v.slice(2),16):Number(v.slice(1));
 return cp>0 && cp<=0x10ffff ? String.fromCodePoint(cp) : '';
});
const esc = s => String(s ?? '').replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]/g,'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'})[c]);
const regexes = new Map();
function elements(xml,tag) {
 if(!regexes.has(tag))regexes.set(tag,new RegExp('<(?:[\\w.-]+:)?'+tag+'(?=[\\s/>])([^>]*?)(?:\\s*/>|>([\\s\\S]*?)</(?:[\\w.-]+:)?'+tag+'\\s*>)','g'));
 return xml.matchAll(regexes.get(tag));
}
const first = (xml,tag) => elements(xml,tag).next().value;
const attr = (a,n) => decode(a.match(new RegExp('(?:^|\\s)'+n+'\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')'))?.slice(1).find(x=>x!==undefined));
const ncol = s => [...s].reduce((a,c)=>a*26+c.charCodeAt(0)-64,0);
function letters(n) {let s='';for(;n>0;n=Math.floor((n-1)/26))s=String.fromCharCode(65+(n-1)%26)+s;return s;}
function typedAttributes(a,names) {
 return names.flatMap(k=>{const v=attr(a,k);return /^-?\d+(?:\.\d+)?$|^(?:true|false)$/.test(v)?[' '+k+'="'+v+'"']:[];}).join('');
}
function textRuns(body) {
 return [...elements(body.replace(/<(?:[\w.-]+:)?rPh\b[^>]*>[\s\S]*?<\/(?:[\w.-]+:)?rPh>/g,''),'t')].map(m=>decode(m[2])).join('');
}
function readParts(bytes,zip,names) {
 return zip.unzipSync(bytes,{filter:entry=>{
  if(!names.has(entry.name))return false;
  if(entry.originalSize>MAX_XML)throw Error('입고 내역 XML이 지원 크기를 초과했습니다.');
  return true;
 }});
}
function partPath(target) {
 const parts=[];
 for(const p of (target.startsWith('/')?target.slice(1):'xl/'+target).split('/')){
  if(p==='..'){if(!parts.length)throw Error('입고 내역 파일 경로가 올바르지 않습니다.');parts.pop();}
  else if(p&&p!=='.')parts.push(p);
 }
 return parts.join('/');
}
function readSource(bytes,zip) {
 const meta=readParts(bytes,zip,new Set(['xl/workbook.xml','xl/_rels/workbook.xml.rels']));
 if(!meta['xl/workbook.xml']||!meta['xl/_rels/workbook.xml.rels'])throw Error('입고 내역 엑셀 파일을 열 수 없습니다.');
 const wb=decoder.decode(meta['xl/workbook.xml']),rels=decoder.decode(meta['xl/_rels/workbook.xml.rels']);
 const sheets=[...elements(wb,'sheet')].map(m=>({name:attr(m[1],'name'),id:attr(m[1],'r:id')||decode(m[1].match(/\s[\w.-]+:id="([^"]+)"/)?.[1])}));
 const intakeNames=['물품입고내역','화물입고내역','입고내역','입고목록','cargolist','receivinglist','inboundcargo','goodsreceived','ລາຍການຮັບສິນຄ້າ'];
 const named=sheets.find(s=>intakeNames.includes(nameKey(s.name)));
 const variants=sheets.filter(s=>intakeNames.some(n=>nameKey(s.name).startsWith(n)));
 const sheet=named??(variants.length===1?variants[0]:null);
 if(!sheet)return null;
 const parts=new Map([...elements(rels,'Relationship')].filter(m=>attr(m[1],'TargetMode')!=='External').map(m=>[attr(m[1],'Id'),{type:attr(m[1],'Type').split('/').pop(),path:partPath(attr(m[1],'Target'))}]));
 const sheetPart=parts.get(sheet.id);if(sheetPart?.type!=='worksheet')throw Error('입고 내역 시트 연결을 찾을 수 없습니다.');
 const byType=type=>[...parts.values()].find(p=>p.type===type)?.path;
 const styles=byType('styles'), theme=byType('theme'), strings=byType('sharedStrings');
 const files=readParts(bytes,zip,new Set([sheetPart.path,styles,theme,strings]));
 if(!files[sheetPart.path]||(styles&&!files[styles]))throw Error('입고 내역 시트 또는 원본 서식을 찾을 수 없습니다.');
 return {name:sheet.name,xml:decoder.decode(files[sheetPart.path]),styles:files[styles],theme:files[theme],
  strings:[...elements(decoder.decode(files[strings]),'si')].map(m=>textRuns(m[2]||'')),
  date1904:/^(1|true)$/.test(attr(first(wb,'workbookPr')?.[1]||'','date1904'))};
}
function cells(body,strings,max=MAX_COL) {
 const result=new Map();
 for(const [,a,inner=''] of elements(body,'c')){
  const ref=attr(a,'r').match(/^([A-Z]+)\d+$/);if(!ref)continue;
  const col=ncol(ref[1]);if(col>max)continue;
  const t=attr(a,'t'),raw=first(inner,'v')?.[2]??'',formula=first(inner,'f');
  let value=null;
  if(t==='s')value=raw!==''?strings[Number(raw)]??null:null;
  else if(t==='inlineStr')value=textRuns(inner);
  else if(t==='str'||t==='d')value=decode(raw);
  else if((!t||t==='n')&&raw.trim()!==''&&Number.isFinite(Number(raw)))value=Number(raw);
  const style=attr(a,'s');
  result.set(col,{value,style:/^\d+$/.test(style)?Number(style):0,formula:formula?decode(formula[2]||''):null});
 }
 return result;
}
function findHeader(sheet) {
 for(const [,a,body=''] of elements(sheet.xml,'row')){
  const n=Number(attr(a,'r'));if(n>50)break;
  const row=cells(body,sheet.strings),columns=new Map();let no=0;
  for(const [c,cell] of row){
   const label=nameKey(cell.value),field=fields.get(label);
   if(field&&!Array.from(columns.values()).includes(field))columns.set(c,field);
   else if(['no','number','순번','번호'].includes(label))no ||= c;
  }
  const box=[...columns].find(([,f])=>f==='box_number')?.[0]??no;
  if(!box||!Array.from(columns.values()).includes('quantity')||!Array.from(columns.values()).some(f=>['invoice_number','consignee_name'].includes(f)))continue;
  columns.set(box,'box_number');if(no&&no!==box)columns.set(no,'ordinal');
  return {n,box,quantity:[...columns].find(([,f])=>f==='quantity')[0],columns,last:Math.max(...columns.keys())};
 }
 throw Error('등록된 입고 내역의 화물번호·수량 열을 확인해 주세요.');
}
function renderCell(c,n,value,style=0){
 const a=' r="'+letters(c)+n+'"'+(style?' s="'+style+'"':'');
 if(value==null||value==='')return '<c'+a+'/>';
 return typeof value==='number'?'<c'+a+'><v>'+value+'</v></c>':'<c'+a+' t="inlineStr"><is><t xml:space="preserve">'+esc(value)+'</t></is></c>';
}
function columnsXml(sheet,end){
 const cols=[];
 for(const [,a] of elements(sheet,'col')){
  const min=Number(attr(a,'min')),max=Math.min(end,Number(attr(a,'max')));
  if(min>=1&&max>=min)cols.push('<col min="'+min+'" max="'+max+'"'+typedAttributes(a,['width','style','hidden','bestFit','customWidth','outlineLevel','collapsed'])+'/>');
 }
 return cols.length?'<cols>'+cols.join('')+'</cols>':'';
}
const rowFormat=['ht','customHeight','hidden','s','customFormat','outlineLevel','collapsed','thickTop','thickBot'];
const safeSnapshotQty = cell => cell?.value===0 || String(cell?.value??'').trim()==='0';
function emptySlot(row,h) {
 for(const [c,field] of h.columns){
  if(['box_number','quantity','ordinal'].includes(field))continue;
  const cell=row.get(c);
  if(cell?.formula==null&&cell?.value!=null&&String(cell.value).trim()!=='')return false;
 }
 const qty=row.get(h.quantity);
 return qty?.value==null||qty.value===''||safeSnapshotQty(qty);
}
// Older forms can repeat a whole block of preprinted box numbers. Prefer the
// row with matching source identifiers, then an occupied row, then the first slot.
function matchScore(slot,columns,db){
 let score=slot.empty?0:1;
 for(const [col,field] of columns){
  const weight={invoice_number:32,consignee_phone:8,consignee_name:4,sender_name:2}[field];
  if(!weight)continue;
  const old=slot.row.get(col);
  if(!old||old.formula!==null)continue;
  const normalize=v=>field==='consignee_phone'?String(v??'').replace(/\D/g,''):boxKey(v);
  const current=normalize(db[field]);if(current&&current===normalize(old.value))score+=weight;
 }
 return score;
}
function mergedCells(sheet,lastCol,lastRow){
 const refs=[];
 for(const [,a] of elements(sheet,'mergeCell')){
  const ref=attr(a,'ref'),m=ref.match(/^([A-Z]+)([1-9]\d*):([A-Z]+)([1-9]\d*)$/);
  if(m&&ncol(m[1])<=ncol(m[3])&&ncol(m[3])<=lastCol&&Number(m[2])<=Number(m[4])&&Number(m[4])<=lastRow)refs.push('<mergeCell ref="'+ref+'"/>');
 }
 return refs.length?'<mergeCells count="'+refs.length+'">'+refs.join('')+'</mergeCells>':'';
}

// Only local numeric footer formulas survive the projection. Their caches are
// recomputed from the exported cells, including cargo added after the upload.
function footerNumber(formula,numeric,extraStart,extraEnd,inputStart,inputEnd,summaryRow){
 const get=ref=>numeric.get(ref)??0;
 const sum=formula.match(/^SUM\(\$?([A-Z]+)\$?(\d+):\$?\1\$?(\d+)\)$/i);
 if(sum){
  const col=sum[1].toUpperCase(),from=Number(sum[2]),to=Number(sum[3]);
  if(from<1||to<from||to>=summaryRow)return null;
  let total=0;
  for(const [ref,val] of numeric){const m=/^([A-Z]+)(\d+)$/.exec(ref);if(m[1]!==col)continue;
   const row=Number(m[2]);if((row>=from&&row<=to)||(from<=inputStart&&to>=inputEnd&&row>=extraStart&&row<=extraEnd))total+=val;
  }
  return total;
 }
 if(!/^\$?[A-Z]+\$?\d+(?:\s*[-+]\s*\$?[A-Z]+\$?\d+)*$/.test(formula))return null;
 let total=0;for(const m of formula.replaceAll('$','').matchAll(/([-+]?)\s*([A-Z]+\d+)/g))total+=(m[1]==='-'?-1:1)*get(m[2]);return total;
}
export function projectCargoSheet(files,sourceBytes,shipments,meta,zip,fieldValue,labels){
 const sheet=readSource(sourceBytes,zip);if(!sheet)return false;
 const h=findHeader(sheet),byBox=new Map(),matches=new Map(),out=[],footers=[],numeric=new Map();
 for(const row of shipments){const key=boxKey(row.box_number);if(key&&byBox.has(key))throw Error('항차 화물번호가 중복되었습니다.');if(key)byBox.set(key,row);}
 const useFormValues=meta.fullForm===true&&meta.layoutSource==='voyage';
 let last=0,inputEnd=0,exampleStyles=new Map(),exampleRowFormat='';
 const rowTag=(n,props,content)=>'<row r="'+n+'"'+props+'>'+content+'</row>';
 const numberAt=(col,n,value)=>{if(typeof value==='number'&&Number.isFinite(value))numeric.set(letters(col)+n,value);};
 function renderData(n,row,db,slot,zero,props){
  const values=[];
  for(let c=1;c<=h.last;c++){
   const field=h.columns.get(c),original=row.get(c);let v=null;
   if(db&&field){
    v=field==='ordinal'?(typeof original?.value==='number'?original.value:n-h.n):fieldValue(db,field,sheet.date1904);
    if(field==='box_number'&&typeof original?.value==='number')v=original.value;
   }
   else if(field==='ordinal'&&typeof original?.value==='number')v=original.value;
   else if(slot!=null&&field==='box_number')v=slot;
   else if(zero&&field==='quantity')v=0;
   if(original||v!=null){numberAt(c,n,v);values.push(renderCell(c,n,v,original?.style??exampleStyles.get(c)));}
  }
  return rowTag(n,props,values.join(''));
 }
 for(const [,a,body=''] of elements(sheet.xml,'row')){
  const n=Number(attr(a,'r'));if(!Number.isInteger(n)||n<=last||n>MAX_ROW)throw Error('입고 내역의 원본 행 번호가 올바르지 않습니다.');
  last=n;const row=cells(body,sheet.strings,h.last),props=typedAttributes(a,rowFormat);
  if(n<=h.n){
   const values=[];
   for(const [c,cell] of row){
    let value=null;
    if(n===h.n){const field=h.columns.get(c);value=field&&meta.language&&meta.language!=='ko'?labels[field]??cell.value:useFormValues||field?cell.value:null;}
    else if(useFormValues&&cell.formula===null)value=cell.value;
    else if(n===1&&c===h.box)value='LK Group · '+meta.route+' · '+meta.year+' · V'+meta.voyage;
    values.push(renderCell(c,n,value,cell.style));
   }
   out.push(rowTag(n,props,values.join('')));continue;
  }
  const label=row.get(h.box)?.value,key=boxKey(label),db=byBox.get(key);
  if(!db&&isFooter(String(label??'').trim())){
   footers.push({index:out.length,n,props,row});out.push('');continue;
  }
  if(row.has(h.box)&&!exampleStyles.size){
   exampleStyles=new Map([...row].map(([c,cell])=>[c,cell.style]));exampleRowFormat=typedAttributes(a,['ht','customHeight']);
  }
  const empty=emptySlot(row,h);
  const showSlot=meta.fullForm ? (numberedBox.test(key)||(empty&&key.length>0&&key.length<=64)) : (empty&&numberedBox.test(key));
  if(db||showSlot)inputEnd=n;
  const slot={n,row,props,label:showSlot?label:null,zero:(meta.fullForm||empty)&&safeSnapshotQty(row.get(h.quantity)),empty,index:out.length};
  out.push('');
  if(!db){out[slot.index]=renderData(n,row,null,slot.label,slot.zero,props);continue;}
  const previous=matches.get(db);
  if(!previous){matches.set(db,slot);continue;}
  const replace=matchScore(slot,h.columns,db)>matchScore(previous,h.columns,db);
  const unused=replace?previous:slot;
  out[unused.index]=renderData(unused.n,unused.row,null,unused.label,unused.zero,unused.props);
  if(replace)matches.set(db,slot);
 }
 const originalEnd=last,extraStart=last+1;
 for(const [db,slot] of matches)out[slot.index]=renderData(slot.n,slot.row,db,null,false,slot.props);
 for(const db of shipments)if(!matches.has(db)){
  if(++last>MAX_ROW)throw Error('입고 내역이 엑셀 최대 행 수를 초과합니다.');
  out.push(renderData(last,new Map(),db,null,false,exampleRowFormat));
 }
 for(const {index,n,props,row} of footers){
  const vals=[];
  for(const [c,cell] of row){
   let v=null;
   if(c===h.box)v=cell.value;
   else if(cell.formula)v=footerNumber(cell.formula,numeric,extraStart,last,h.n+1,inputEnd,n);
   else if(useFormValues&&(typeof cell.value==='number'||/^(?:kg|kgs|cbm|box|boxes|개|박스|상자|pcs)$/i.test(String(cell.value??'').trim())))v=cell.value;
   numberAt(c,n,v);vals.push(renderCell(c,n,v,cell.style));
  }
  out[index]=rowTag(n,props,vals.join(''));
 }
 const ns='http://schemas.openxmlformats.org/spreadsheetml/2006/main';
 const format=first(sheet.xml,'sheetFormatPr');
 files['xl/worksheets/sheet1.xml']=encoder.encode('<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="'+ns+'"><dimension ref="A1:'+letters(h.last)+last+'"/>'+
  (format?'<sheetFormatPr'+typedAttributes(format[1],['baseColWidth','defaultColWidth','defaultRowHeight','customHeight','zeroHeight'])+'/>':'')+
  columnsXml(sheet.xml,h.last)+'<sheetData>'+out.join('')+'</sheetData>'+mergedCells(sheet.xml,h.last,originalEnd)+'</worksheet>');
 if(sheet.styles)files['xl/styles.xml']=sheet.styles;
 if(sheet.theme)files['xl/theme/theme1.xml']=sheet.theme;
 // A fresh one-sheet workbook has no names or relationships from the upload.
 let workbook=decoder.decode(files['xl/workbook.xml']).replace(/(<(?:\w+:)?sheet\s[^>]*?\bname=")[^"]*(")/,(_,a,b)=>a+esc(sheet.name)+b);
 if(sheet.date1904){
  if(/<(?:\w+:)?workbookPr\b/.test(workbook))workbook=workbook.replace(/(<(?:\w+:)?workbookPr\b)([^>]*?)(\/?>)/,(_,a,b,c)=>a+b.replace(/\sdate1904="[^"]*"/,'')+' date1904="1"'+c);
  else workbook=workbook.replace(/<((?:\w+:)?)sheets\b/,(_,p)=>'<'+p+'workbookPr date1904="1"/><'+p+'sheets');
 }
 files['xl/workbook.xml']=encoder.encode(workbook);
 return true;
}
