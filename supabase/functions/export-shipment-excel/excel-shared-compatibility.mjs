// Excel's shared-formula representation cannot store cross-sheet reference or
// calculated range tokens (MS-XLSB 2.5.98.98 SharedParsedFormula).


import {Buffer} from 'node:buffer';
export const EXCEL_SHARED_COMPATIBILITY_VERSION=1;
const dec=new TextDecoder(),enc=new TextEncoder();
const decode=s=>s.replace(/&(quot|apos|amp|lt|gt|#x[0-9a-f]+|#\d+);/gi,(match,code)=>{
 if(code[0]==='#')return String.fromCodePoint(code[1].toLowerCase()==='x'?parseInt(code.slice(2),16):Number(code.slice(1)));
 return {quot:'"',apos:"'",amp:'&',lt:'<',gt:'>'}[code]??match;
});
const encode=s=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
const attr=(tag,name)=>tag.match(new RegExp('(?:^|\\s)'+name+'="([^"]*)"'))?.[1];
const sharedFormula=/<f\b(?=[^>]*\bt="shared")[^>]*?(?:\/>|>[^<]*<\/f>)/g;
const masterFormula=/<f\b(?=[^>]*\bt="shared")(?=[^>]*\bref=")[^>]*>([^<]+)<\/f>/g;
const cellAt=(xml,index)=>{
 const start=xml.lastIndexOf('<c ',index);
 const cell=start<0?null:attr(xml.slice(start,xml.indexOf('>',start)+1),'r');
 if(!cell)throw Error('Missing cell address for Excel shared formula');
 return cell;
};
function unsafe(formula){
 const expressions=formula.replace(/"(?:[^"]|"")*"/g,'');
 return /!|:\s*(?:(?:_xlfn\.)?[A-Z][A-Z0-9_.]*\s*\(|\()|\)\s*:/.test(expressions.toUpperCase());
}
function point(ref){
 const m=/^\$?([A-Z]{1,3})\$?([1-9]\d*)$/.exec(ref||'');
 if(!m)return null;
 return [Array.from(m[1]).reduce((n,c)=>n*26+c.charCodeAt(0)-64,0),Number(m[2])];
}
const columnNumber=s=>Array.from(s.toUpperCase()).reduce((n,c)=>n*26+c.charCodeAt(0)-64,0);
function columnName(n){let s='';for(;n;n=Math.floor((n-1)/26))s=String.fromCharCode(65+(n-1)%26)+s;return s;}
function offsetAxis(axis,offset,letters){
 const absolute=axis[0]==='$',v=absolute?axis.slice(1):axis;
 const initial=letters?columnNumber(v):Number(v),limit=letters?16384:1048576;
 if(initial>limit)return axis;
 const next=initial+(absolute?0:offset);
 if(next<1||next>limit)throw Error('Relative Excel formula reference exceeds worksheet dimensions');
 return (absolute?'$':'')+(letters?columnName(next):String(next));
}
// Quoted literals, quoted sheet names, external workbook prefixes and function
// names are opaque. Excel also permits entire-row and entire-column ranges.
const references=/"(?:[^"]|"")*"|'(?:[^']|'')*'|\[[^\]]*\]|(?<![\p{L}\p{N}_.])(?:[\p{L}\p{N}_.]+:)?[\p{L}\p{N}_.]+!|(?<![\p{L}\p{N}_.])(?:\$?[A-Z]{1,3}:\$?[A-Z]{1,3}|\$?[1-9]\d*:\$?[1-9]\d*|\$?[A-Z]{1,3}\$?[1-9]\d*)(?![\p{L}\p{N}_.]|\s*[(!])/giu;
function copyFormula(formula,from,to){
 const dc=to[0]-from[0],dr=to[1]-from[1];if(!dc&&!dr)return formula;
 return formula.replace(references,token=>{
  if(/^["'\[]/.test(token)||token.endsWith('!'))return token;
  if(token.includes(':')){
   const isColumn=/[a-z]/i.test(token);
   return token.split(':').map(axis=>offsetAxis(axis,isColumn?dc:dr,isColumn)).join(':');
  }
  const [,column,row]=/^(\$?[A-Z]+)(\$?\d+)$/i.exec(token);
  if(columnNumber(column.replace('$',''))>16384||Number(row.replace('$',''))>1048576)return token;
  return offsetAxis(column,dc,true)+offsetAxis(row,dr,false);
 });
}
// Each worksheet gets one master scan. Only affected sheets and shared groups
// are rewritten. Ordinary formulas, array formulas, values, styles and metadata
// stay byte-identical. A previously marked BASE bypasses this operation entirely.
export function normalizeExcelSharedFormulas(files,{scanBytes=false}={}){
 let expandedGroups=0,expandedCells=0;
 for(const [path,data] of Object.entries(files)){
  if(!/^xl\/worksheets\/[^/]+\.xml$/.test(path))continue;
  // The master regex below requires this exact ASCII token. Inspect the bytes
  // first so an ordinary or independent-array sheet never needs decoding.
  if(scanBytes && data instanceof Uint8Array && Buffer.from(data.buffer,data.byteOffset,data.byteLength).indexOf('t="shared"')<0)continue;
  const xml=dec.decode(data),repairs=new Map();
  for(const m of xml.matchAll(masterFormula)){
   const formula=decode(m[1]);if(!unsafe(formula))continue;
   const tag=m[0].slice(0,m[0].indexOf('>')+1),id=attr(tag,'si'),first=cellAt(xml,m.index);
   const [left,right]=String(attr(tag,'ref')||'').split(':');
   const low=point(left),high=point(right||left);
   if(!/^\d+$/.test(id||'')||repairs.has(id)||!low||!high||first!==left||low[0]>high[0]||low[1]>high[1])throw Error('Invalid Excel shared formula master in '+path);
   repairs.set(id,{formula,first,low,high,masters:0});
  }
  if(!repairs.size)continue;
  const next=xml.replace(sharedFormula,(tag,offset)=>{
   const open=tag.slice(0,tag.indexOf('>')+1),group=repairs.get(attr(open,'si'));
   if(!group)return tag;
   const cell=cellAt(xml,offset),coordinates=point(cell);
   if(!coordinates||coordinates.some((n,i)=>n<group.low[i]||n>group.high[i]))throw Error('Shared formula outside its range in '+path);
   const source=tag.slice(open.length).replace(/<\/f>$/,'');
   if(source&&++group.masters!==1)throw Error('Duplicate Excel shared formula master in '+path);
   const attributes=open.slice(2).replace(/\s+(?:t|si|ref)="[^"]*"/g,'').replace(/\s*\/?>$/,'');
   expandedCells++;
   return '<f'+attributes+'>'+encode(copyFormula(group.formula,group.low,coordinates))+'</f>';
  });
  files[path]=enc.encode(next);expandedGroups+=repairs.size;
 }
 return {version:EXCEL_SHARED_COMPATIBILITY_VERSION,expanded_groups:expandedGroups,expanded_cells:expandedCells};
}
