from pathlib import Path
import json
here=Path(__file__).resolve().parent
toansi=lambda x:x.encode('cp949').decode('latin1').replace('\n','\r\n')
prefix="""' LK_PARTIAL_RECIPIENT_V4 registry state is scoped to one suggestion pass.
Private mLPFacts As Variant
Private mLPCount As Long
Private mLPCache As Collection
Private mLPCollisions As Collection
Private mLPVerified As Collection
"""
insert=toansi((here/'match.vba').read_text()+'\n'+(here/'ui.vba').read_text()+'\n')
edits=[
 ("Private mLKRows(6 To 1005) As Boolean",toansi(prefix)+"Private mLKRows(6 To 1005) As Boolean"),
 ("    If LKCSQueuePaste(Sh, Target) Then Exit Sub","    If LKPAccept(Sh, Target) Then Exit Sub\r\n    If LKCSQueuePaste(Sh, Target) Then Exit Sub"),
 ("' LK_STATEMENT_EVENTS_V2",insert+"\r\n' LK_STATEMENT_EVENTS_V2"),
 ("    If IsError(enteredName) Or IsError(enteredPhone) Then GoTo Render","""    If IsError(enteredName) Or IsError(enteredPhone) Then GoTo Render
    If LKPHandleRow(ws, r, records, idx, CStr(enteredName), CStr(enteredPhone), snapshot, candidateRows, sample, listed) Then Exit Sub
    If Left$(snapshot, 1) = "Y" Then LKPClearStored r""".replace('\n','\r\n')),
 ("    records = registry.Range(\"G6:J\" & registryLast).Value2","    Set mLPCache = Nothing\r\n    records = registry.Range(\"G6:J\" & registryLast).Value2"),
]
extra="""const toString=b=>{let s='';for(let i=0;i<b.length;i+=4096)s+=String.fromCharCode(...b.subarray(i,i+4096));return s;};
const fromString=s=>Uint8Array.from(s,c=>c.charCodeAt(0));
const equal=(a,b)=>a.length===b.length&&a.every((v,i)=>v===b[i]);
export function upgradePartialRecipientProject(projectBytes,api){
  const same=state=>({project:projectBytes,changed:false,state});
  if(!projectBytes)return same('absent');
  const c=api.readCompound(projectBytes),e=c.entries.find(e=>e.name==='ThisWorkbook'),cache=c.entries.find(e=>e.name==='_VBA_PROJECT');
  if(!e||!e.data||e.data[0]!==1||!cache||cache.data.length!==7||c.entries.some(e=>e.name.startsWith('__SRP_')&&e.size||/signature/i.test(e.name)))return same('unsupported');
  let src=toString(api.decompressVba(e.data));
  if(src.includes("' LK_PARTIAL_RECIPIENT_V4\\r\\n")&&src.includes('If LKPAccept(Sh, Target) Then Exit Sub'))return same('already-v4');
  if(!src.includes("' LK_RECEIPT_PASTE_QUEUE_V3\\r\\n")||src.includes('Private Function LKPAccept('))return same('unsupported');
  for(const [before,after] of edits){
    const i=src.indexOf(before);
    if(i<0||src.indexOf(before,i+before.length)>=0)return same('unsupported');
    src=src.slice(0,i)+after+src.slice(i+before.length);
  }
  const orig=c.entries.filter(v=>v.type===2&&v!==e).map(v=>[v.name,v.data.slice()]);
  e.data=api.compressVba(fromString(src));
  const project=api.writeCompound(c),after=api.readCompound(project);
  if(after.entries.length!==c.entries.length||after.entries.some((v,i)=>v.name!==c.entries[i].name||v.type!==c.entries[i].type||!equal(v.raw.slice(0,116),c.entries[i].raw.slice(0,116))))throw Error('Altered class directory');
  for(const [name,b] of orig)if(!equal(after.entries.find(v=>v.name===name).data,b))throw Error('Altered independent stream');
  if(toString(api.decompressVba(after.entries.find(v=>v.name==='ThisWorkbook').data))!==src)throw Error('VBA module did not roundtrip');
  return {project,changed:true,state:'upgraded-v3-to-v4'};
}
"""
(here.parent/'partial-recipient-v4.mjs').write_text('const edits='+json.dumps(edits,ensure_ascii=True,indent=1)+';\n'+extra)
