const binaryString = bytes => Array.from(bytes, v => String.fromCharCode(v)).join('');
const equal = (a,b) => a.length===b.length && a.every((v,i)=>v===b[i]);
export function upgradeUnifiedRecipientProject(projectBytes,api){
  const unchanged = state => ({project:projectBytes, changed:false, state});
  if(!projectBytes)return unchanged('absent');
  const c=api.readCompound(projectBytes);
  const e=c.entries.find(v=>v.name==='ThisWorkbook'), cache=c.entries.find(v=>v.name==='_VBA_PROJECT');
  if(!e||e.data?.[0]!==1||cache?.data?.length!==7||c.entries.some(v=>(v.name.startsWith('__SRP_')&&v.size)||/signature/i.test(v.name)))return unchanged('unsupported');
  let src=binaryString(api.decompressVba(e.data));
  if(src.includes("' LK_UNIFIED_RECIPIENT_V5\r\n") && src.includes('Private Function LKUOwner('))return unchanged('already-v5');
  if(!src.includes("' LK_PARTIAL_RECIPIENT_V4\r\n") || !src.includes('If LKPAccept(Sh, Target) Then Exit Sub'))return unchanged('unsupported');
  for(const [kind,from,to,value] of edits){
    const begin=src.indexOf(from);
    if(begin<0||src.indexOf(from,begin+from.length)!==-1)return unchanged('unsupported');
    const end=kind==='block'?src.indexOf(to,begin+from.length):begin+from.length;
    if(end<0)return unchanged('unsupported');
    src=src.slice(0,begin)+(kind==='block'?value:to)+src.slice(end);
  }
  const preserved=c.entries.filter(v=>v.type===2&&v!==e).map(v=>[v.name,v.data.slice()]);
  e.data=api.compressVba(Uint8Array.from(src,ch=>ch.charCodeAt(0)));
  const project=api.writeCompound(c), actual=api.readCompound(project);
  if(actual.entries.length!==c.entries.length||actual.entries.some((v,i)=>v.name!==c.entries[i].name||v.type!==c.entries[i].type||!equal(v.raw.slice(0,116),c.entries[i].raw.slice(0,116))))throw Error('Altered VBA directory');
  for(const [name,data] of preserved)
    if(!equal(actual.entries.find(v=>v.name===name).data,data))throw Error('Altered independent VBA stream');
  if(binaryString(api.decompressVba(actual.entries.find(v=>v.name==='ThisWorkbook').data))!==src)throw Error('VBA source did not roundtrip');
  return {project,changed:true,state:'upgraded-v4-to-v5'};
}
