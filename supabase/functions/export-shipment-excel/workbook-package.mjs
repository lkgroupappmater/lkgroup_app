// Validate the OPC links used by every generated Excel package. This is a
// package integrity check; native Excel/Open XML schema tests remain separate.
const dec=new TextDecoder(),enc=new TextEncoder();
const text=v=>typeof v==='string'?v:dec.decode(v||new Uint8Array());
const unescape=s=>String(s).replaceAll('&quot;','"').replaceAll('&apos;',"'").replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&amp;','&');
const attr=(s,n)=>unescape(s.match(new RegExp(`(?:^|\\s)${n}="([^"]*)"`))?.[1]||'');
const tags=(xml,name)=>[...xml.matchAll(new RegExp(`<(?:[\\w.-]+:)?${name}\\b[^>]*>`,`g`))].map(m=>m[0]);
export const WORKBOOK_PACKAGE_VERSION='2026-11-21.package-links-v1';
export const BASE_COMPACTION_VERSION='2026-12-03.base-compact-v1';

// Preserve each drawing's relationship ID, dimensions and original pixels. Normal
// DrawingML and its VML fallback often contain two identical EMF files.
export function compactWorkbook(files){
 const groups=new Map(),duplicates=new Map(),links=new Map();
 const types=text(files['[Content_Types].xml']);
 const overrides=new Map(tags(types,'Override').map(t=>[attr(t,'PartName').slice(1),attr(t,'ContentType')]));
 const defaults=new Map(tags(types,'Default').map(t=>[attr(t,'Extension').toLowerCase(),attr(t,'ContentType')]));
 for(const path of Object.keys(files).sort()){
  const match=/^xl\/media\/(image\d+)\.(emf|wmf|png|jpe?g|gif|bmp)$/i.exec(path);
  if(!match || files['xl/media/_rels/'+match[1]+'.'+match[2]+'.rels'])continue;
  const bytes=files[path],ext=match[2].toLowerCase(),mime=overrides.get(path)||defaults.get(ext);
  if(!mime)continue;
  const key=[ext,mime,bytes.length].join('/');
  const candidates=groups.get(key)||[];
  const original=candidates.find(p=>identical(files[p],bytes));
  if(original)duplicates.set(path,original);
  else {candidates.push(path);groups.set(key,candidates);}
 }
 const unsafe=new Set();
 if(duplicates.size){
  for(const path of Object.keys(files)){
   if(path.endsWith('.rels')){
    const source=sourcePart(path);
    for(const tag of tags(text(files[path]),'Relationship')){
     if(attr(tag,'TargetMode')==='External')continue;
     const target=attr(tag,'Target'),part=resolve(source,target);
     if(!duplicates.has(part))continue;
     if(!attr(tag,'Type').endsWith('/image')||!target.endsWith(part.split('/').pop())||!tag.includes('Target="'+target+'"')){unsafe.add(part);continue;}
     const list=links.get(part)||[];
     list.push({path,tag,target});links.set(part,list);
    }
   }else if(/^xl\/(drawings|ctrlProps)\/.*\.(vml|xml)$/i.test(path)){
    const xml=text(files[path]);
    for(const part of duplicates.keys())if(xml.includes('/'+part.split('/').pop()))unsafe.add(part);
   }
  }
 }
 const edits=new Map(),removed=new Set();let bytesSaved=0,relCount=0;
 for(const [part,original] of duplicates){
  if(unsafe.has(part)||!links.has(part))continue;
  for(const {path,tag,target} of links.get(part)){
   const newTarget=target.slice(0,-part.split('/').pop().length)+original.split('/').pop();
   const xml=edits.get(path)??text(files[path]);
   edits.set(path,xml.replace(tag,()=>tag.replace('Target="'+target+'"','Target="'+newTarget+'"')));relCount++;
  }
  bytesSaved+=files[part].length;removed.add(part);
 }
 for(const [path,xml] of edits)files[path]=enc.encode(xml);
 if(removed.size){
  for(const path of removed)delete files[path];
  const newTypes=types.replace(/<(?:[\w.-]+:)?Override\b[^>]*\/>/g,tag=>removed.has(attr(tag,'PartName').slice(1))?'':tag);
  if(newTypes!==types)files['[Content_Types].xml']=enc.encode(newTypes);
 }
 const wb=text(files['xl/workbook.xml']);
 // A newly generated workbook must populate derived values once. Further edits
 // should use Excel's dependency graph, including when the user saves a voyage.
 const calc=wb.replace(/<calcPr\b[^>]*>/,tag=>tag.replace(/\bforceFullCalc="(?:1|true)"/,'forceFullCalc="0"'));
 if(wb!==calc)files['xl/workbook.xml']=enc.encode(calc);
 return {version:BASE_COMPACTION_VERSION,duplicate_images_removed:removed.size,rewired_image_links:relCount,uncompressed_bytes_removed:bytesSaved,smart_calculation:!/\bforceFullCalc="(?:1|true)"/.test(calc),changed:removed.size>0||calc!==wb};
}
function identical(a,b){
 if(a.length!==b.length)return false;
 for(let i=0;i<a.length;i++)if(a[i]!==b[i])return false;
 return true;
}
function sourcePart(path){
 if(path==='_rels/.rels')return '';
 const m=path.match(/^(.*\/)?_rels\/([^/]+)\.rels$/);
 if(!m)throw Error(`Invalid Excel relationship path: ${path}`);
 return (m[1]||'')+m[2];
}
function resolve(source,target){
 let value=target.split('#')[0];if(!value)return source;
 try{value=decodeURIComponent(value);}catch{throw Error('Invalid Excel relationship target encoding');}
 const parent=source.slice(0,source.lastIndexOf('/')+1),parts=[];
 for(const p of (value.startsWith('/')?value.slice(1):parent+value).split('/')){
  if(p==='..'){if(!parts.length)throw Error('Excel relationship escapes package');parts.pop();}
  else if(p&&p!=='.')parts.push(p);
 }
 return parts.join('/');
}
export function discardCalculationChain(files){
 const paths=new Set(['xl/calcChain.xml']);let relationships=0,contentTypes=0,parts=0;
 const relPath='xl/_rels/workbook.xml.rels';
 if(files[relPath]){
  const before=text(files[relPath]),after=before.replace(/<(?:[\w.-]+:)?Relationship\b[^>]*(?:\/>|>[\s\S]*?<\/(?:[\w.-]+:)?Relationship>)/g,tag=>{
   if(!attr(tag,'Type').endsWith('/calcChain'))return tag;
   paths.add(resolve('xl/workbook.xml',attr(tag,'Target')));relationships++;return '';
  });if(after!==before)files[relPath]=enc.encode(after);
 }
 const types='[Content_Types].xml';
 if(files[types]){
  const before=text(files[types]),after=before.replace(/<(?:[\w.-]+:)?Override\b[^>]*(?:\/>|>[\s\S]*?<\/(?:[\w.-]+:)?Override>)/g,tag=>{
   if(!attr(tag,'ContentType').endsWith('spreadsheetml.calcChain+xml'))return tag;
   paths.add(resolve('',attr(tag,'PartName')));contentTypes++;return '';
  });if(after!==before)files[types]=enc.encode(after);
 }
 for(const path of paths)if(files[path]){delete files[path];parts++;}
 return {parts,relationships,content_types:contentTypes};
}
export function validateWorkbookPackage(files){
 for(const p of ['[Content_Types].xml','_rels/.rels','xl/workbook.xml','xl/_rels/workbook.xml.rels'])if(!files[p])throw Error(`Excel package missing ${p}`);
 let relationshipCount=0;const workbookRelations=new Map();
 for(const path of Object.keys(files).filter(p=>p.endsWith('.rels'))){
  const source=sourcePart(path),seen=new Set();if(source&&!files[source])throw Error(`Excel relationship source missing: ${source}`);
  for(const tag of tags(text(files[path]),'Relationship')){
   const id=attr(tag,'Id'),target=attr(tag,'Target');if(!id||seen.has(id))throw Error(`Excel relationship ID missing or duplicated: ${path}/${id}`);seen.add(id);relationshipCount++;
   if(attr(tag,'TargetMode')==='External')continue;
   if(!target)throw Error(`Excel relationship target missing: ${path}/${id}`);
   const part=resolve(source,target);if(!files[part])throw Error(`Excel relationship target not found: ${path} -> ${part}`);
   if(path==='xl/_rels/workbook.xml.rels')workbookRelations.set(id,part);
  }
 }
 const defaults=new Set(),overrides=new Set();
 for(const tag of tags(text(files['[Content_Types].xml']),'Default')){
  const ext=attr(tag,'Extension').toLowerCase();if(!ext||defaults.has(ext))throw Error('Excel default content type duplicated');defaults.add(ext);
 }
 for(const tag of tags(text(files['[Content_Types].xml']),'Override')){
  const part=resolve('',attr(tag,'PartName'));if(!files[part])throw Error(`Excel content type target not found: ${part}`);
  if(overrides.has(part))throw Error(`Excel content type duplicated: ${part}`);overrides.add(part);
 }
 for(const path of Object.keys(files))if(path!=='[Content_Types].xml'&&!path.endsWith('/')&&!overrides.has(path)&&!defaults.has(path.split('.').pop().toLowerCase()))throw Error(`Excel content type missing: ${path}`);
 const names=new Set(),ids=new Set();let sheetCount=0;
 for(const tag of tags(text(files['xl/workbook.xml']),'sheet')){
  const name=attr(tag,'name').toLowerCase(),id=attr(tag,'sheetId'),rel=attr(tag,'r:id');
  if(!name||names.has(name)||!id||ids.has(id))throw Error('Excel sheet name or ID missing/duplicated');names.add(name);ids.add(id);sheetCount++;
  if(!workbookRelations.has(rel))throw Error(`Excel sheet relationship missing: ${name}`);
 }
 if(!sheetCount)throw Error('Excel workbook contains no sheets');
 return {version:WORKBOOK_PACKAGE_VERSION,part_count:Object.keys(files).length,relationship_count:relationshipCount,sheet_count:sheetCount,package_errors:0};
}
