import {buildCargoWorkbookResult,cargoFields} from './workbook.mjs';
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Content-Type':'application/json'};
const json=(status,body)=>new Response(JSON.stringify(body),{status,headers});
async function loadForm(admin,routeKey,year,voyage){
 const exact=voyage==null?null:await admin.from('shipment_excel_templates').select('storage_path').eq('route_key',routeKey).eq('shipment_year',year).eq('voyage',voyage).maybeSingle();
 if(exact?.error)throw exact.error;
 const base=exact?.data?null:await admin.from('shipment_excel_base_templates').select('storage_path').eq('route_key',routeKey).eq('active',true).maybeSingle();
 if(base?.error)throw base.error;
 const record=exact?.data??base?.data;
 if(!record)return {bytes:null,kind:'numbered'};
 const path=String(record.storage_path??''),kind=exact?.data?'voyage':'base';
 if(path.startsWith('database://')){
  const hash=path.slice('database://'.length);
  if(!/^[a-f0-9]{64}$/.test(hash))throw Error('입고 양식 원본 식별자가 올바르지 않습니다.');
  const {data,error}=await admin.from('shipment_excel_source_files').select('content_base64,byte_size').eq('sha256',hash).single();
  if(error||!data)throw Error('등록된 입고 양식 원본을 읽을 수 없습니다.');
  const bytes=Uint8Array.from(atob(data.content_base64),c=>c.charCodeAt(0));
  const digest=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),b=>b.toString(16).padStart(2,'0')).join('');
  if(bytes.length!==data.byte_size||digest!==hash)throw Error('입고 양식 원본 검증에 실패했습니다.');
  return {bytes,kind};
 }
 const {data,error}=await admin.storage.from('shipment-excel-templates').download(path);
 if(error||!data)throw Error('등록된 입고 양식 원본을 읽을 수 없습니다.');
 return {bytes:new Uint8Array(await data.arrayBuffer()),kind};
}
export function createCargoListHandler({createClient,url,anonKey,serviceKey,zip,uuid=()=>crypto.randomUUID()}){
 return async req=>{
  if(req.method==='OPTIONS')return new Response('ok',{headers});
  if(req.method!=='POST')return json(405,{error:'POST required'});
  const authorization=req.headers.get('Authorization')||'',jwt=authorization.replace(/^Bearer\s+/i,'');
  if(!jwt)return json(401,{error:'로그인이 필요합니다.'});
  try{
   const admin=createClient(url,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
   const {data:auth,error:authError}=await admin.auth.getUser(jwt);
   if(authError||!auth?.user?.id)return json(401,{error:'로그인이 필요합니다.'});
   const {data:profile,error:profileError}=await admin.from('profiles').select('role,approval_status,deletion_status').eq('id',auth.user.id).maybeSingle();
   if(profileError)throw profileError;
   if(!profile||!['admin','staff','partner'].includes(profile.role)||profile.approval_status!=='approved'||profile.deletion_status!=='active')return json(403,{error:'승인된 관리자 권한이 필요합니다.'});
   const body=await req.json(),year=Number(body.shipment_year),voyage=String(body.voyage||'').trim(),routeKey=String(body.route_key||'');
   if(!routeKey||!Number.isInteger(year)||year<1900||year>2199||!voyage||voyage==='00'||voyage==='all'||voyage.length>40)return json(400,{error:'운송 경로와 항차를 선택해 주세요.'});
   // All cargo reads use the caller's JWT and normal RLS, including partner scope.
   const reader=createClient(url,anonKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
   // route_definitions deliberately denies direct authenticated SELECT.
   // Use the same role-aware catalog RPC as the existing app and web menus.
   const {data:catalog,error:routeError}=await reader.rpc(profile.role==='admin'?'admin_route_definitions':'list_route_catalog_definitions');
   if(routeError)throw routeError;
   const route=(catalog||[]).find(r=>r.route_key===routeKey&&!r.deleted_at&&r.status!=='deleted');
   if(!route)return json(404,{error:'운송 경로를 찾을 수 없습니다.'});
   const rows=[];let lastId=null;
   for(;;){
    let query=reader.from('shipments').select(cargoFields.join(',')).eq('route',route.display_name).eq('shipment_year',year).eq('voyage',voyage).is('deleted_at',null).is('deletion_requested_at',null).order('id',{ascending:true}).limit(1000);
    if(lastId!=null)query=query.gt('id',lastId);
    const {data,error}=await query;if(error)throw error;
    rows.push(...(data||[]));if(!data?.length||data.length<1000)break;
    const next=data[data.length-1].id;if(next===lastId)throw Error('Cargo pagination did not advance');lastId=next;
   }
   if(!rows.length&&profile.role==='partner')return json(404,{error:'선택 항차에 조회 가능한 화물이 없습니다.'});
   const form=await loadForm(admin,routeKey,year,voyage);
   if(!rows.length&&form.kind!=='voyage')return json(404,{error:'선택 항차의 입고 원본 또는 조회 가능한 화물이 없습니다.'});
   const safe=v=>String(v).replace(/[^A-Za-z0-9_-]/g,'_');
   const fileName=`${safe(route.file_prefix||routeKey)}_${year}_V${safe(voyage)}_CARGO_LIST.xlsx`;
   const folder=profile.role==='partner'?`partner-cargo/${auth.user.id}`:`${routeKey}/${year}/V${safe(voyage)}`;
   const path=`${folder}/${uuid()}_${fileName}`;
   const meta={route:route.display_name,year,voyage,language:body.language,fullForm:profile.role!=='partner'};
   const build=f=>buildCargoWorkbookResult(rows,{...meta,layoutSource:f.kind},zip,f.bytes);
   let result=build(form);
   if(form.kind==='voyage'&&result.layoutSource==='numbered'){
    // Some regional workbooks only contain airline or invoice sheets.
    const base=await loadForm(admin,routeKey,year,null);
    if(base.bytes)result=build(base);
   }
   const {bytes,layoutSource}=result;
   const {error}=await admin.storage.from('shipment-excel-exports').upload(path,bytes,{contentType:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',upsert:false});
   if(error)throw error;
   return json(200,{ok:true,file_name:fileName,storage_path:path,shipment_count:rows.length,layout_source:layoutSource});
  }catch(error){return json(500,{error:error?.message||'Excel 다운로드 실패'});}
 };
}
