// Restore recorded SEA template font/align transitions only in their original sheet and cells.
// All strings in the profile are font/align definitions and coordinates.
import { seaFontProfile as reference } from './sea-font-profile.mjs';
const enc=new TextEncoder(),dec=new TextDecoder();
const text=b=>typeof b==='string'?b:dec.decode(b||new Uint8Array());
const attr=(s,k)=>(s.match(new RegExp('(?:^|\\s)'+k+'="([^"]*)"'))||[])[1];
function set(s,key,value){
 const re=new RegExp('\\s'+key+'="[^"]*"');
 if(value==null)return s.replace(re,'');
 if(re.test(s))return s.replace(re,' '+key+'="'+value+'"');
 return s.replace(/\s*\/?>$/,m=>' '+key+'="'+value+'"'+m);
}
const norm=s=>s.replace(/\s+\/>/g,'/>').replace(/>\s+</g,'><');
function ranges(spec){
 const result=new Map();
 for(const [value,area] of spec){
  for(const span of area.split(' ')){
   const m=/^([A-Z]+)(\d+)(?::([A-Z]+)(\d+))?$/.exec(span);
   if(!m||m[3]&&m[1]!==m[3])throw Error('Invalid SEA formatting range');
   for(let r=+m[2];r<=+(m[4]||m[2]);r++)result.set(m[1]+r,value);
  }
 }
 return result;
}
function table(xml,name,item){
 const section=xml.match(new RegExp('<'+name+'\\b[^>]*>([\\s\\S]*?)</'+name+'>'));
 if(!section)throw Error('Missing '+name+' style table');
 return [...section[1].matchAll(new RegExp('<'+item+'\\b[^>]*?(?:/\\s*>|>[\\s\\S]*?</'+item+'>)','g'))].map(m=>m[0]);
}
function replaceTable(xml,name,arr){
 return xml.replace(new RegExp('(<'+name+'\\b[^>]*>)[\\s\\S]*?</'+name+'>'),(_,tag)=>set(tag,'count',arr.length)+arr.join('')+'</'+name+'>');
}
const align=/<alignment\b[^>]*?(?:\/>|>[\s\S]*?<\/alignment>)/;
function resolveSheets(files){
 const rels=new Map([...text(files['xl/_rels/workbook.xml.rels']).matchAll(/<Relationship\b[^>]*>/g)].map(m=>[attr(m[0],'Id'),attr(m[0],'Target')]));
 const map=new Map();
 for(const [tag] of text(files['xl/workbook.xml']).matchAll(/<sheet\b[^>]*>/g)){
  const target=rels.get(attr(tag,'r:id'));
  if(target)map.set(attr(tag,'name'),target.startsWith('/')?target.slice(1):'xl/'+target.replace(/^\.\//,''));
 }
 return map;
}
const policy=Object.entries(reference.sheets).map(([sheet,s])=>({sheet,refs:ranges(s.cells),
 rich:ranges(s.rich.map(([a,b,area])=>[[a,b],area])),rows:new Map(s.heights.map(([k,x,y])=>[String(k),[x,y]])),columns:s.columns}));
export const SEA_FONT_REPAIR_VERSION='2026-12-28.sea-original-fonts-v1';
export function repairSeaReferencePresentation(files,routeKey){
 const report={version:SEA_FONT_REPAIR_VERSION,changed:false,cells:0,columns:0,heights:0,rich_cells:0,added_fonts:0,added_styles:0};
 if(routeKey!=='kr_la_sea')return report;
 const paths=resolveSheets(files);
 if(!policy.every(x=>paths.has(x.sheet)))return report;
 const source=text(files['xl/styles.xml']),fonts=table(source,'fonts','font'),xfs=table(source,'cellXfs','xf');
 const fIndex=new Map(fonts.map((f,i)=>[norm(f),i])),xIndex=new Map(xfs.map((f,i)=>[norm(f),i]));
 const patchCache=new Map(),originalFonts=fonts.length,originalStyles=xfs.length;
 function findStyle(id,ri){
  const cacheKey=id+':'+ri;
  if(patchCache.has(cacheKey))return patchCache.get(cacheKey);
  const xf=xfs[id];if(!xf)return id;
  const tag=xf.slice(0,xf.indexOf('>')+1);
  const [[badFont,badAlign,badApply],[goodFont,goodAlign,goodApply]]=reference.styles[ri];
  const currentFont=attr(tag,'fontId')||'0',currentAlign=(align.exec(xf)||[''])[0];
  if(norm(fonts[currentFont]||'')!==norm(badFont)||norm(currentAlign)!==norm(badAlign)||(attr(tag,'applyAlignment')||'')!==badApply){
   patchCache.set(cacheKey,id);return id;
  }
  let fid=fIndex.get(norm(goodFont));
  if(fid===undefined){fid=fonts.length;fonts.push(goodFont);fIndex.set(norm(goodFont),fid);}
  let top=set(tag,'fontId',fid);
  if(badFont!==goodFont)top=set(top,'applyFont','1');
  top=set(top,'applyAlignment',goodApply||null);
  let changed=top+xf.slice(tag.length);
  if(currentAlign)changed=changed.replace(currentAlign,()=>goodAlign);
  else if(goodAlign){
   if(top.endsWith('/>'))changed=top.slice(0,-2)+'>'+goodAlign+'</xf>';
   else changed=top+goodAlign+xf.slice(tag.length);
  }
  let result=xIndex.get(norm(changed));
  if(result===undefined){result=xfs.length;xfs.push(changed);xIndex.set(norm(changed),result);}
  patchCache.set(cacheKey,result);return result;
 }
 for(const sheet of policy){
  const path=paths.get(sheet.sheet),xml=text(files[path]);if(!xml)continue;
  const next=xml.replace(/<c\b[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g,cell=>{
   const tag=cell.slice(0,cell.indexOf('>')+1),ref=attr(tag,'r'),rule=sheet.refs.get(ref);
   if(rule!==undefined){
    const id=Number(attr(tag,'s')||0),out=findStyle(id,rule);
    if(out!==id){cell=set(tag,'s',out)+cell.slice(tag.length);report.cells++;}
   }
   const rich=sheet.rich.get(ref);
   if(rich&&cell.includes('<is>')){
    const [bad,good]=rich;
    let changed=false;
    const result=cell.replace(/<rPr\b[^>]*>[\s\S]*?<\/rPr>/g,run=>run.replace(/<sz\b[^>]*\/>/g,sz=>{
     if(attr(sz,'val')!==bad)return sz;
     changed=true;return set(sz,'val',good);
    }));
    if(changed){cell=result;report.rich_cells++;}
   }
   return cell;
  }).replace(/<row\b[^>]*>/g,tag=>{
   const rule=sheet.rows.get(attr(tag,'r'));if(!rule||attr(tag,'ht')!==rule[0])return tag;
   report.heights++;return set(set(tag,'ht',rule[1]),'customHeight',rule[1]===null?null:'1');
  }).replace(/<col\b[^>]*>/g,tag=>{
   const min=Number(attr(tag,'min')),max=Number(attr(tag,'max'));
   const rule=sheet.columns.find(([lo,hi])=>min>=lo&&max<=hi);if(!rule)return tag;
   const id=Number(attr(tag,'style')||0),out=findStyle(id,rule[2]);
   if(out===id)return tag;
   report.columns++;return set(tag,'style',out);
  });
  if(next!==xml){files[path]=enc.encode(next);report.changed=true;}
 }
 report.added_fonts=fonts.length-originalFonts;report.added_styles=xfs.length-originalStyles;
 if(report.added_fonts||report.added_styles)files['xl/styles.xml']=enc.encode(replaceTable(replaceTable(source,'fonts',fonts),'cellXfs',xfs));
 return report;
}
