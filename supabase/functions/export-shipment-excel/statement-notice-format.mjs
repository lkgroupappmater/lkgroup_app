import {deliverySheetIndex} from './shared-delivery-layout.mjs';
import {richTextValue} from './cell-text-format.mjs';

const linkedMinimumFormula = /^"((?:[^"]|"")*)"&'Row data'!\$[A-Z]+\$[1-9]\d*&"((?:[^"]|"")*)"$/;
const decoder = new TextDecoder();
const encoder = new TextEncoder();
const read = bytes => decoder.decode(bytes);
const attr = (tag, name) => tag.match(new RegExp('\\s' + name + '="([^"]*)"'))?.[1];

function sheetNotices(xml, strings) {
  const ranges = new Map();
  for (const [tag] of xml.matchAll(/<mergeCell\b[^>]*>/g)) {
    const range = attr(tag, 'ref');
    const match = range?.match(/^([A-Z]+)(\d+):([A-Z]+)\2$/);
    if (!match || Number(match[2]) < 7) continue;
    const row = Number(match[2]);
    if (!ranges.has(row)) ranges.set(row, new Map());
    ranges.get(row).set(match[1] + match[2], range);
  }
  const notices = [];
  for (const [row] of xml.matchAll(/<row\b[^>]*?(?:\/>|>[\s\S]*?<\/row>)/g)) {
    const tag = row.slice(0, row.indexOf('>') + 1);
    const merged = ranges.get(Number(attr(tag, 'r')));
    if (!merged) continue;
    for (const [cell] of row.matchAll(/<c\b[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g)) {
      const open = cell.slice(0, cell.indexOf('>') + 1);
      const ref = attr(open, 'r');
      if (!merged.has(ref)) continue;
      const formulaBody = cell.match(/<f\b[^>]*>([\s\S]*?)<\/f>/)?.[1];
      const formula = formulaBody && richTextValue('<t>' + formulaBody + '</t>');
      if (/<f\b/.test(cell) && !(formula && linkedMinimumFormula.test(formula))) continue;
      const value = cell.match(/<v>([\s\S]*?)<\/v>/)?.[1];
      const type = attr(open, 't');
      const label = type === 's' ? strings[Number(value)] : type === 'inlineStr' ? richTextValue(cell) : type === 'str' ? richTextValue('<t>' + (value ?? '') + '</t>') : '';
      if (!/^\s*[*＊※•]/u.test(label || '')) continue;
      notices.push({ref, range: merged.get(ref), label, ...(formula ? {formula} : {}), style: Number(attr(open, 's') || 0),
        height: attr(tag, 'ht'), rowStyle: attr(tag, 's'), customHeight: attr(tag, 'customHeight'), hidden: attr(tag, 'hidden')});
    }
  }
  return notices;
}

function noticeSheets(files) {
  const strings = [...read(files['xl/sharedStrings.xml']).matchAll(/<si\b[^>]*?(?:\/>|>[\s\S]*?<\/si>)/g)].map(([si]) => richTextValue(si));
  const out = [];
  for (const sheet of deliverySheetIndex(files)) {
    if (!/^(?:L[A-Z]+\s*\S|이름\()|명세서|가견적/i.test(sheet.name) || !files[sheet.path]) continue;
    const xml = read(files[sheet.path]);
    const notices = sheetNotices(xml, strings);
    if (notices.length) out.push({path: sheet.path, notices});
  }
  return out;
}

export function captureStatementNotices(files) {
  return noticeSheets(files);
}

// A merged row normally retains the original typography on the blank members.
// When the entire row reverted, use the approved KR-LA sea four-line footer only.
export function repairStatementNotices(files, tables, approvedSeaBase=false) {
  let changed = 0;
  const xfs = tables.cellXfs.slice(), fonts=tables.fonts.slice();
  const fontSize = xf => Number(attr(fonts[Number(attr(xf, 'fontId') || 0)]?.match(/<sz\b[^>]*>/)?.[0] || '', 'val'));
  const align = xf => xf.match(/<alignment\b[^>]*?(?:\/>|>[\s\S]*?<\/alignment>)/)?.[0] || '';
  const seaPaths = approvedSeaBase ? new Set(deliverySheetIndex(files).filter(s=>s.name==='명세서 빠르게 확인'||/^LKS\s+(?:\d+|XX)$/i.test(s.name)).map(s=>s.path)) : new Set();
  function approvedFont(size){
    const f='<font><b/><sz val="'+size+'"/><color theme="1"/><name val="맑은 고딕"/><family val="3"/><charset val="129"/><scheme val="minor"/></font>';
    const found=fonts.indexOf(f);
    return found<0?fonts.push(f)-1:found;
  }
  function withTypography(old,fontId,alignment){
    const oldAlign=align(old);
    let next=old.endsWith('/>')&&!old.includes('</xf>')?old.slice(0,-2)+'></xf>':old;
    next=next.replace(/^<xf\b[^>]*>/,tag=>{
      for(const [k,v] of [['fontId',fontId],['applyFont','1'],['applyAlignment','1']]){
        tag=attr(tag,k)===undefined?tag.replace(/>$/,' '+k+'="'+v+'">'):tag.replace(new RegExp('\\s'+k+'="[^"]*"'),' '+k+'="'+v+'"');
      }
      return tag;
    });
    next=oldAlign?next.replace(oldAlign,()=>alignment):next.replace(/<protection\b|<extLst\b|<\/xf>/,t=>alignment+t);
    const found=xfs.indexOf(next);
    return found<0?xfs.push(next)-1:found;
  }
  for (const {path, notices} of noticeSheets(files)) {
    let xml=read(files[path]), dirty=false;
    const full=notices.filter(n=>/^A\d+:N\d+$/.test(n.range));
    const minimum=full.find(n=>/모든 비용은/.test(n.label));
    const start=minimum?Number(minimum.ref.slice(1)):0;
    const known=seaPaths.has(path)&&start>0&&[0,1,2,3].every(offset=>full.some(n=>n.ref==='A'+(start+offset)));
    for(const notice of full){
      const old=xfs[notice.style];if(!old)throw Error('Unknown Excel notice style: '+notice.ref);
      const row=Number(notice.ref.slice(1)),offset=row-start, approved=known&&offset>=0&&offset<=3;
      if(!approved&&!/^\s*[*＊]\s*(?:모든 비용은|입[.·]출고지를|물품 도착 및 출고 후|물품 출고 후)/u.test(notice.label))continue;
      if(!(fontSize(old)>0&&fontSize(old)<=12)||!['general','left'].includes(attr(align(old),'horizontal')||'general'))continue;
      const rowPattern=new RegExp('<row\\b[^>]*\\br="'+row+'"[^>]*>[\\s\\S]*?</row>');
      const rowXml=xml.match(rowPattern)?.[0];if(!rowXml)continue;
      const member=new RegExp('^([A-N])'+row+'$');
      const peers=[];
      for(const [tag] of rowXml.matchAll(/<c\b[^>]*>/g)){
        const ref=attr(tag,'r');if(!member.test(ref)||ref===notice.ref)continue;
        const xf=xfs[Number(attr(tag,'s')||0)]||'',alignment=align(xf);
        peers.push(fontSize(xf)>12&&attr(alignment,'horizontal')==='center'?[attr(xf,'fontId'),alignment]:null);
      }
      const unanimous=peers.length===13&&peers[0]&&peers.every(p=>p&&p[0]===peers[0][0]&&p[1]===peers[0][1]);
      if(!unanimous&&!approved)continue;
      const size=offset%2?28:26;
      const [fontId,alignment]=unanimous?peers[0]:[approvedFont(size),'<alignment horizontal="center" vertical="center"/>'];
      let fixed=rowXml.replace(/<c\b[^>]*>/g,tag=>{
        const ref=attr(tag,'r');if(!member.test(ref)||(!approved&&ref!==notice.ref))return tag;
        const oldId=Number(attr(tag,'s')||0),xf=xfs[oldId];if(!xf)throw Error('Unknown footer member format');
        if(ref!==notice.ref&&(fontSize(xf)>12||!['general','left'].includes(attr(align(xf),'horizontal')||'general')))return tag;
        const id=withTypography(xf,fontId,alignment);
        return attr(tag,'s')===undefined?tag.replace(/\/?>(?=$)/,end=>' s="'+id+'"'+end):tag.replace(/\ss="\d+"/,' s="'+id+'"');
      });
      if(approved&&Number(notice.height||0)<size)fixed=fixed.replace(/^<row\b[^>]*>/,tag=>tag.replace(/\s(?:ht|customHeight)="[^"]*"/g,'').replace(/>$/,' ht="'+(size===28?'40.2':'39.6')+'" customHeight="1">'));
      xml=xml.replace(rowPattern,()=>fixed);dirty=true;changed++;
    }
    if(dirty)files[path]=encoder.encode(xml);
  }
  if(fonts.length>tables.fonts.length){
    const xml=read(files['xl/styles.xml']).replace(/<fonts\b[^>]*>[\s\S]*?<\/fonts>/,block=>block.replace(/\bcount="\d+"/,'count="'+fonts.length+'"').replace('</fonts>',()=>fonts.slice(tables.fonts.length).join('')+'</fonts>'));
    files['xl/styles.xml']=encoder.encode(xml);
  }
  if (xfs.length > tables.cellXfs.length) {
    const styles = read(files['xl/styles.xml']).replace(/<cellXfs\b[^>]*>[\s\S]*?<\/cellXfs>/, block =>
      block.replace(/\bcount="\d+"/, 'count="' + xfs.length + '"').replace('</cellXfs>', () => xfs.slice(tables.cellXfs.length).join('') + '</cellXfs>'));
    files['xl/styles.xml'] = encoder.encode(styles);
  }
  return changed;
}
