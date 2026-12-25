import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.57.4';
import { CARRIERS, STATUSES, trackingNumber, carrierUrl, fetchTracking, mergeEvents, canSeePhoto, laoTimestamp } from './carriers.mjs';
import { receiptKey, statementInput, referenceInput, rowStatement, canManageParcel, mapLimited, maskName, maskPhone, photoPaths, deliveryGroup } from './statements.mjs';
import { localizeTracking } from './tracking-text.mjs';
import { decodePhotos, readBody, MAX_PHOTOS } from './photos.mjs';
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS'};
const json=(status:number,data:unknown)=>new Response(JSON.stringify(data),{status,headers:{...cors,'Content-Type':'application/json','Cache-Control':'no-store'}});
class ApiError extends Error{constructor(public status:number,code:string){super(code)}}
const must=(ok:unknown,code:string,status=400)=>{if(!ok)throw new ApiError(status,code)};
const uuid=(v:unknown)=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const text=(v:unknown,max:number)=>{const s=String(v??'').trim();must(s.length<=max,'FIELD_TOO_LONG');return s};
const dbResult=(r:any)=>{if(r.error)throw new ApiError(r.error.code==='23505'?409:500,r.error.code==='23505'?'DUPLICATE_TRACKING':'DATABASE_ERROR');return r.data};
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return json(405,{error:'METHOD_NOT_ALLOWED'});
 try{
  const token=req.headers.get('Authorization')?.replace(/^Bearer\s+/i,'');must(token,'LOGIN_REQUIRED',401);
  const db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
  const auth=await db.auth.getUser(token);must(!auth.error&&auth.data.user,'LOGIN_REQUIRED',401);
  const user=auth.data.user!;
  const profile=dbResult(await db.from('profiles').select('id,role,name,phone,approval_status,deletion_status,deleted_at').eq('id',user.id).maybeSingle());
  must(profile&&!profile.deleted_at&&!['pending','deleted'].includes(profile.deletion_status)&&!['pending','rejected'].includes(profile.approval_status),'ACCOUNT_NOT_ACTIVE',403);
  const allowed=dbResult(await db.rpc('consume_domestic_tracking_limit',{p_user_id:user.id}));must(allowed,'TOO_MANY_REQUESTS',429);
  const raw=await readBody(req);
  let b:any;try{b=JSON.parse(raw)}catch{throw new ApiError(400,'INVALID_REQUEST')}
  must(b&&typeof b==='object'&&!Array.isArray(b),'INVALID_REQUEST');
  const manager=['admin','staff'].includes(profile.role),partner=profile.role==='partner',operator=manager||partner;
  const cargoFields='id,box_number,invoice_number,receipt_number,route,shipment_year,voyage,customer_id,consignee_name,consignee_phone,deleted_at,deletion_requested_at';
  const shipment=async(id:number|null)=>id?dbResult(await db.from('shipments').select(cargoFields).eq('id',id).maybeSingle()):null;
  async function allRows(query:any) {
   const rows=[];
   for(let page=0;page<21;page++){
    const batch=dbResult(await query().range(page*500,page*500+499));rows.push(...batch);
    must(rows.length<=10000,'NARROW_SEARCH');if(batch.length<500)return rows;
   }
   throw new ApiError(400,'NARROW_SEARCH');
  }
  async function findCargo(input:any,receiptOnly=false){
   const number=text(input.receipt_number??input.statement_number,80);
   must(/^[A-Za-z0-9][A-Za-z0-9 .\/_-]{0,79}$/.test(number),'INVALID_STATEMENT');
   const route=text(input.route,160),voyage=text(input.voyage,40);
   const year=input.shipment_year==null||input.shipment_year===''?null:Number(input.shipment_year);
   must(year===null||Number.isInteger(year)&&year>=1900&&year<=2200,'INVALID_YEAR');
   const rows=dbResult(await db.rpc('domestic_find_delivery_cargo',{p_number:number,p_route:route||null,p_year:year,p_voyage:voyage||null,p_receipt_only:receiptOnly}));
   must(rows.length<=500,'NARROW_SEARCH');return rows;
  }
  const statementCache=new Map<string,Promise<any>>();
  async function resolveStatement(input:any){
   const value=statementInput(input),key=JSON.stringify(value);
   if(!statementCache.has(key))statementCache.set(key,(async()=>{
    const rows=await findCargo(value,true);
    const identities=new Set(rows.map((r:any)=>JSON.stringify([r.route,r.shipment_year,receiptKey(r.voyage),receiptKey(r.receipt_number)])));
    must(identities.size<=1,'AMBIGUOUS_STATEMENT');
    const first=rows[0];
    return {statement:first?{route:first.route,shipment_year:first.shipment_year,voyage:first.voyage,receipt_number:first.receipt_number}:value,rows};
   })());
   return await statementCache.get(key);
  }
  const companyChecked=new Set<number>(),companyAllowed=new Set<number>();
  async function loadCompanyAccess(rows:any[]){
   if(operator)return;
   const ids=[...new Set(rows.filter(Boolean).map(r=>Number(r.id)))].filter(id=>Number.isSafeInteger(id)&&!companyChecked.has(id));
   for(let offset=0;offset<ids.length;offset+=500){
    const batch=ids.slice(offset,offset+500);
    const allowed=dbResult(await db.rpc('member_company_shipment_ids',{p_owner:user.id,p_ids:batch}));
    batch.forEach(id=>companyChecked.add(id));
    (allowed??[]).forEach((id:number)=>companyAllowed.add(Number(id)));
   }
  }
  async function photoAccess(row:any,s:any){
   if(operator)return true;
   const ref=rowStatement(row);
   if(ref){const linked=await resolveStatement(ref);await loadCompanyAccess(linked.rows);return linked.rows.length>0&&linked.rows.every((r:any)=>canSeePhoto(profile,{},r)||companyAllowed.has(Number(r.id)));}
   await loadCompanyAccess([s]);
   return canSeePhoto(profile,row,s)||!!s&&companyAllowed.has(Number(s.id));
  }
  const photoCache=new Map<string,Promise<string|null>>();
  // Direct number lookups and paged responses can omit other users of a file.
  // Classify only already-authorized URLs, in batches across the whole response.
  async function waybillPhotoOwners(paths:string[]){
   const owners=new Map<string,string>(),chunks:string[][]=[];
   // Paths are generated by storage uploads. Keep each PostgREST filter small
   // and exclude filter syntax. Unrecognized paths remain in the gallery.
   const safe=paths.filter(path=>/^[A-Za-z0-9_./-]{1,160}$/.test(path));
   for(let i=0;i<safe.length;i+=16)chunks.push(safe.slice(i,i+16));
   await mapLimited(chunks,async (batch:string[])=>{
    try{
     const list=batch.join(',');
     const [active,removed,files]=await Promise.all([
      allRows(()=>db.from('domestic_parcels').select('id,photo_path,photo_paths')
       .or(`photo_paths.ov.{${list}},photo_path.in.(${list})`).order('id')),
      allRows(()=>db.from('domestic_parcel_removals').select('parcel_id,photo_paths')
       .overlaps('photo_paths',batch).order('id')),
      db.from('waybill_intake_files').select('path,waybill_intake_batches(purpose)').in('path',batch)
     ]);
     // The confirmed parcel link is authoritative even after manual OCR correction.
     const purpose=new Map<string,string>();
     for(const file of dbResult(files))purpose.set(file.path,file.waybill_intake_batches?.purpose??'unknown');
     for(const path of batch){
      if(purpose.has(path)?purpose.get(path)!=='waybill':path.startsWith('intake/'))continue;
      const linked=active.filter(row=>row.photo_path===path||row.photo_paths?.includes(path));
      if(linked.length!==1)continue;
      const owner=linked[0];
      if(removed.some(row=>row.parcel_id!==owner.id&&row.photo_paths?.includes(path)))continue;
      // Old uploads have no purpose. Only a dedicated primary is identifiable.
      if(!purpose.has(path)&&path!==(owner.photo_path??owner.photo_paths?.[0]))continue;
      owners.set(path,owner.id);
     }
    }catch{
     // A metadata failure must not turn a completed write into a failed request.
     console.warn('domestic-tracking: waybill photo classification unavailable');
    }
   },2);
   return owners;
  }
  async function serialize(row:any){
   const s=await shipment(row.shipment_id),own=await photoAccess(row,s);
   const statement=rowStatement(row)??(s?.receipt_number?{route:s.route,shipment_year:s.shipment_year,voyage:s.voyage,receipt_number:s.receipt_number}:null);
   const paths=photoPaths(row);let photo_urls:any[]=[];
   if(own)photo_urls=await Promise.all(paths.map((path:string)=>{
    if(!photoCache.has(path))photoCache.set(path,(async()=>{
     if(!operator&&path.startsWith('intake/')){
      const linked=await allRows(()=>db.from('domestic_parcels').select('*').contains('photo_paths',[path]).order('id'));
      for(const other of linked)if(!await photoAccess(other,await shipment(other.shipment_id)))return null;
      const removed=await allRows(()=>db.from('domestic_parcel_removals').select('snapshot').contains('photo_paths',[path]).order('id'));
      for(const {snapshot:other} of removed)if(!await photoAccess(other,await shipment(other.shipment_id)))return null;
     }
     const r=await db.storage.from('domestic-waybills').createSignedUrl(path,600);return r.error?null:r.data.signedUrl;
    })());
    return photoCache.get(path);
   }));
   const managed_photos=canManageParcel(profile,row)?paths.map((path:string,i:number)=>({path,url:photo_urls[i]??null})):[];
   photo_urls=photo_urls.filter(Boolean);
   const events=own?row.events:(row.events??[]).map((e:any,i:number)=>({key:`redacted:${i}`,occurred_at:e.occurred_at,status:e.status,source:e.source,description:'',location:''}));
   return {id:row.id,carrier:row.carrier,is_reference_photo:row.is_reference_photo===true,carrier_name:CARRIERS[row.carrier]?.name??'',tracking_number:row.tracking_number,
    delivery_kind:row.delivery_kind,service_kind:row.service_kind,origin:own?row.origin:'',destination:own?row.destination:'',
    status:row.status,events,sync_state:row.sync_state,sync_error:row.sync_error,checked_at:row.checked_at,synced_at:row.synced_at,
    official_url:own&&!row.is_reference_photo?carrierUrl(row.carrier,row.tracking_number):null,integration:CARRIERS[row.carrier]?.mode??'reference_photo',
    managed_photos,has_photo:paths.length>0,photo_url:photo_urls[0]??null,photo_urls,waybill_photo_urls:[] as string[],photo_count:paths.length,photo_restricted:paths.length>0&&(!own||photo_urls.length<paths.length),
    group_key:deliveryGroup(row,s),link_scope:row.link_scope??(s?'cargo':'standalone'),statement,
    reference_type:row.reference_type??null,reference_number:row.reference_number??null,
    shipment_id:own?row.shipment_id:null,
    cargo:own&&s?{id:s.id,box_number:s.box_number,invoice_number:s.invoice_number,receipt_number:s.receipt_number,route:s.route,shipment_year:s.shipment_year,voyage:s.voyage}:null,
    receiver_name:own?row.receiver_name:maskName(row.receiver_name),receiver_phone:own?row.receiver_phone:maskPhone(row.receiver_phone),recipient_masked:!own,
    created_at:row.created_at,updated_at:row.updated_at,can_manage:canManageParcel(profile,row)};
  }
  async function sync(row:any){
   if(row.is_reference_photo)return row;
   const now=new Date(),cutoff=new Date(now.getTime()-300000).toISOString();
   if(row.checked_at&&row.checked_at>cutoff)return row;
   const claimed=dbResult(await db.from('domestic_parcels').update({checked_at:now.toISOString()}).eq('id',row.id).eq('carrier',row.carrier).eq('tracking_number',row.tracking_number).or(`checked_at.is.null,checked_at.lt.${cutoff}`).select().maybeSingle());
   if(!claimed)return dbResult(await db.from('domestic_parcels').select('*').eq('id',row.id).maybeSingle());
   let update:any;
   try{
    const result=await fetchTracking(row.carrier,row.tracking_number);
    // Re-read to preserve a staff entry made while the carrier request was in flight.
    const latest=dbResult(await db.from('domestic_parcels').select('events,updated_at').eq('id',row.id).maybeSingle());
    if(!latest)return null;
    const events=mergeEvents(latest.events,result.events);
    update={events,status:result.status==='returned'?'returned':events[0]?.status??result.status,updated_at:new Date().toISOString(),origin:result.origin,destination:result.destination,sync_state:'synced',sync_error:null,synced_at:now.toISOString()};
    const saved=dbResult(await db.from('domestic_parcels').update(update).eq('id',row.id).eq('carrier',row.carrier).eq('tracking_number',row.tracking_number).eq('updated_at',latest.updated_at).select().maybeSingle());
    return saved??dbResult(await db.from('domestic_parcels').select('*').eq('id',row.id).maybeSingle());
   }catch(e){
    const code=String((e as Error).message);const known=['CONNECTION_REQUIRED','PLANNED','VERIFICATION_REQUIRED','AUTH_REQUIRED','NOT_FOUND','NO_EVENTS','ANS_ORIGINAL_NUMBER_REQUIRED','RATE_LIMITED','CARRIER_FORMAT_CHANGED'];
    update={sync_state:code==='PLANNED'?'planned':code==='VERIFICATION_REQUIRED'?'verification_required':'error',sync_error:known.includes(code)?code:'CARRIER_UNAVAILABLE'};
   }
   return dbResult(await db.from('domestic_parcels').update(update).eq('id',row.id).eq('carrier',row.carrier).eq('tracking_number',row.tracking_number).select().maybeSingle())??dbResult(await db.from('domestic_parcels').select('*').eq('id',row.id).maybeSingle());
  }
  async function refreshRows(rows:any[]){
   const cutoff=new Date(Date.now()-300000).toISOString();
   const pending=rows.filter(r=>!r.is_reference_photo&&(!r.checked_at||r.checked_at<cutoff)).sort((a,b)=>String(a.checked_at??'').localeCompare(String(b.checked_at??''))).slice(0,20);
   const refreshed=new Map(await mapLimited(pending,async(r:any)=>[r.id,await sync(r)],4));
   return rows.map(r=>refreshed.has(r.id)?refreshed.get(r.id):r).filter(Boolean);
  }
  async function serializeRows(rows:any[]){
   const parcels=await mapLimited(rows,serialize);
   const candidates=rows.map((row,i)=>!row.is_reference_photo&&row.tracking_number&&parcels[i].photo_urls.length?photoPaths(row):[]);
   const owners=await waybillPhotoOwners([...new Set<string>(candidates.flat())]);
   for(const [i,paths] of candidates.entries()){
    for(const path of paths){
     if(owners.get(path)!==rows[i].id)continue;
     const url=await photoCache.get(path);
     if(url&&parcels[i].photo_urls.includes(url))parcels[i].waybill_photo_urls.push(url);
    }
   }
   // Translate only the fields the caller is allowed to read, never the DB row.
   return await localizeTracking(parcels,token);
  }
  async function present(rows:any[]){return await serializeRows(await refreshRows(rows));}
  async function uploadPhotos(body:any,existing:string[]=[],folder=crypto.randomUUID()){
   const decoded=decodePhotos(body);
   let staged:string[]=[];
   if(body.staged_batch_id){
    must(uuid(body.staged_batch_id),'INVALID_ID');
    const batch=dbResult(await db.from('waybill_intake_batches').select('*').eq('id',body.staged_batch_id).eq('owner_id',user.id).maybeSingle());
    must(batch&&batch.purpose==='photos'&&new Date(batch.created_at).getTime()>Date.now()-86400000,'INVALID_IMAGE');
    const files=dbResult(await db.from('waybill_intake_files').select('path,verified_at,size_bytes').eq('batch_id',batch.id));
    must(files.length>0&&files.length<=50&&files.every((f:any)=>f.verified_at&&f.size_bytes<=5242880)&&files.reduce((n:number,f:any)=>n+f.size_bytes,0)<=262144000,'INVALID_IMAGE');
    staged=files.map((f:any)=>f.path);
   }
   must(new Set([...existing,...staged]).size+decoded.length<=MAX_PHOTOS,'TOO_MANY_PHOTOS');
   const created:string[]=[];
   try{
    for(const image of decoded){const path=`${folder}/${crypto.randomUUID()}.${image.ext}`;dbResult(await db.storage.from('domestic-waybills').upload(path,image.bytes,{contentType:image.mime,upsert:false}));created.push(path);}
    return {paths:[...new Set([...existing,...staged,...created])],created};
   }catch(e){if(created.length)await db.storage.from('domestic-waybills').remove(created);throw e;}
  }
  async function linkValues(input:any,old:any=null){
   must(['city','province'].includes(input.delivery_kind),'INVALID_DELIVERY_KIND');must(['domestic','inbound','outbound','ecommerce','express'].includes(input.service_kind),'INVALID_SERVICE_KIND');
   const scope=input.link_scope??input.link_mode??(['statement','reference'].includes(old?.link_scope)?old.link_scope:Object.prototype.hasOwnProperty.call(input,'shipment_id')?(input.shipment_id?'cargo':'standalone'):old?.link_scope??'standalone');
   must(['cargo','statement','reference','standalone'].includes(scope),'INVALID_LINK_SCOPE');
   const resolved=scope==='statement'?await resolveStatement(input.statement??rowStatement(old??{})):null;
   if(resolved)must(resolved.rows.length,'STATEMENT_NOT_FOUND',404);
   const reference=scope==='reference'?referenceInput(input.reference??(input.reference_type?input:old??{})):null;
   const shipment_id=scope==='cargo'?Number(input.shipment_id??old?.shipment_id):null;
   must(shipment_id===null||Number.isSafeInteger(shipment_id)&&shipment_id>0,'INVALID_CARGO');
   const cargo=await shipment(shipment_id);if(shipment_id)must(cargo&&!cargo.deleted_at&&!cargo.deletion_requested_at,'INVALID_CARGO');
   const receiver=cargo??resolved?.rows[0],ref=resolved?.statement;
   return {shipment_id,link_scope:scope,
    link_route:ref?.route??null,link_year:ref?.shipment_year??null,link_voyage:ref?.voyage??null,link_receipt_number:ref?.receipt_number??null,
    statement_route:ref?.route??null,statement_year:ref?.shipment_year??null,statement_voyage:ref?.voyage??null,statement_receipt:ref?.receipt_number??null,
    reference_type:reference?.reference_type??null,reference_number:reference?.reference_number??null,
    delivery_kind:input.delivery_kind,service_kind:reference?.reference_type==='ecommerce'?'ecommerce':input.service_kind,
    receiver_name:text(receiver?.consignee_name??input.receiver_name,160),receiver_phone:text(receiver?.consignee_phone??input.receiver_phone,40),updated_at:new Date().toISOString(),updated_by:user.id};
  }
  if(b.action==='list_groups'){
   must(operator,'FORBIDDEN',403);const page=Math.max(0,Math.min(10000,Math.floor(Number(b.page)||0)));
   const groups=dbResult(await db.rpc('domestic_parcel_group_page',{p_page:page,p_size:10}));
   const rows=groups.slice(0,10).flatMap((g:any)=>g.parcels);must(rows.length<=1000,'NARROW_SEARCH');
   return json(200,{parcels:await present(rows),has_more:groups.length>10,group_count:Math.min(groups.length,10)});
  }
  if(b.action==='contact_lookup'){
   const name=text(b.name,160),phone=text(b.phone,40);
   must(name||phone,'INVALID_CONTACT_SEARCH');
   if(name)must(Array.from(name.replace(/\s/g,'')).length>=2 && /[\p{L}\p{N}]/u.test(name),'INVALID_CONTACT_SEARCH');
   if(phone)must(/^\+?[0-9 ().-]+$/.test(phone) && /^[0-9]{4,15}$/.test(phone.replace(/\D/g,'')),'INVALID_CONTACT_SEARCH');
   const route=text(b.route,160),voyage=text(b.voyage,40);
   const year=b.shipment_year==null||b.shipment_year===''?null:Number(b.shipment_year);
   must(year===null||Number.isInteger(year)&&year>=1900&&year<=2200,'INVALID_YEAR');
   const page=Number(b.page??0);
   must(Number.isInteger(page)&&page>=0&&page<=10000,'INVALID_CONTACT_SEARCH');
   const groups=dbResult(await db.rpc('domestic_contact_parcel_groups',{
    p_owner:user.id,p_name:name,p_phone:phone,p_route:route||null,p_year:year,p_voyage:voyage||null,p_page:page
   }));
   const ids=groups.slice(0,10).flatMap((group:any)=>group.parcel_ids);
   must(ids.length<=200,'NARROW_SEARCH');
   const byId=new Map<string,any>();
   for(let offset=0;offset<ids.length;offset+=50){
    const batch=dbResult(await db.from('domestic_parcels').select('*').in('id',ids.slice(offset,offset+50)));
    for(const row of batch)byId.set(row.id,row);
   }
   const rows=ids.map((id:string)=>byId.get(id)).filter(Boolean);
   // Recheck current access when serializing. A concurrent reassignment must
   // never turn a member's contact query into a masked tracking-number lookup.
   const parcels=(await present(rows)).filter((row:any)=>!row.recipient_masked);
   return json(200,{parcels,has_more:groups.length>10,group_count:new Set(parcels.map((row:any)=>row.group_key)).size});
  }
  if(b.action==='statement_resolve'){
   must(operator,'FORBIDDEN',403);
   const result=await resolveStatement(b);
   return json(200,{statement:result.rows.length?result.statement:null,cargo:result.rows,cargo_count:result.rows.length});
  }
  if(b.action==='statement_lookup'){
   const candidates=await findCargo(b);await loadCompanyAccess(candidates);
   const found=candidates.filter((r:any)=>operator||canSeePhoto(profile,{},r)||companyAllowed.has(Number(r.id)));
   if(!found.length)return json(200,{parcels:[],has_more:false,cargo_count:0});
   const refs=new Map<string,any>();
   for(const r of found)if(r.receipt_number){
    const ref={route:r.route,shipment_year:r.shipment_year,voyage:r.voyage,receipt_number:r.receipt_number};
    refs.set(JSON.stringify([r.route,r.shipment_year,receiptKey(r.voyage),receiptKey(r.receipt_number)]),ref);
   }
   must(refs.size<=1,'NARROW_SEARCH');
   const records=new Map<string,any>();
   for(const r of await allRows(()=>db.from('domestic_parcels').select('*').in('shipment_id',found.map((x:any)=>x.id)).order('created_at').order('id')))records.set(r.id,r);
   for(const ref of refs.values()){
    const rows=await allRows(()=>db.rpc('domestic_parcels_for_statement',{p_route:ref.route,p_year:ref.shipment_year,p_voyage:ref.voyage,p_receipt:ref.receipt_number}));
    for(const r of rows)if(operator||await photoAccess(r,await shipment(r.shipment_id)))records.set(r.id,r);
   }
   const rows=[...records.values()].sort((a:any,b:any)=>String(a.created_at??'').localeCompare(String(b.created_at??''))||String(a.id).localeCompare(String(b.id)));
   const page=Math.max(0,Math.min(10000,Math.floor(Number(b.page)||0)));
   must(!b.grouped||rows.length<=1000,'NARROW_SEARCH');
   const parcels=await present(b.grouped?rows:rows.slice(page*20,page*20+20));
   const statement=[...refs.values()][0]??null;
   const link_context=operator&&statement?{link_scope:'statement',statement,receiver_name:found[0].consignee_name??'',receiver_phone:found[0].consignee_phone??'',delivery_kind:'province',service_kind:'domestic'}:null;
   return json(200,{parcels,has_more:!b.grouped&&rows.length>(page+1)*20,cargo_count:found.length,statement,link_context});
  }
  if(b.action==='reference_lookup'){
   const ref=referenceInput(b),page=Math.max(0,Math.min(10000,Math.floor(Number(b.page)||0)));
   const rows=await allRows(()=>db.from('domestic_parcels').select('*').eq('link_scope','reference').eq('reference_type',ref.reference_type).eq('reference_number',ref.reference_number).order('created_at').order('id'));
   const visible=rows.filter((r:any)=>operator||canSeePhoto(profile,r,null));
   must(!b.grouped||visible.length<=1000,'NARROW_SEARCH');
   const parcels=await present(b.grouped?visible:visible.slice(page*20,page*20+20));
   return json(200,{parcels,has_more:!b.grouped&&visible.length>(page+1)*20,cargo_count:0,reference:ref});
  }
  if(b.action==='lookup'){
   const number=trackingNumber(b.tracking_number);must(!b.carrier||CARRIERS[b.carrier],'INVALID_CARRIER');
   let q=db.from('domestic_parcels').select('*').eq('tracking_number',number);if(b.carrier)q=q.eq('carrier',b.carrier);
   const rows=dbResult(await q.limit(5)),found=new Map(rows.map((r:any)=>[r.id,r]));
   if(b.grouped)for(const r of rows){
    const s=await shipment(r.shipment_id);if(!await photoAccess(r,s))continue;
    const ref=rowStatement(r)??(s?.receipt_number?{route:s.route,shipment_year:s.shipment_year,voyage:s.voyage,receipt_number:s.receipt_number}:null);
    let related:any[]=[];
    if(ref)related=await allRows(()=>db.rpc('domestic_parcels_for_statement',{p_route:ref.route,p_year:ref.shipment_year,p_voyage:ref.voyage,p_receipt:ref.receipt_number}));
    else if(r.reference_number)related=await allRows(()=>db.from('domestic_parcels').select('*').eq('reference_type',r.reference_type).eq('reference_number',r.reference_number).order('created_at').order('id'));
    for(const child of related)if(await photoAccess(child,await shipment(child.shipment_id)))found.set(child.id,child);
   }
   must(found.size<=1000,'NARROW_SEARCH');return json(200,{parcels:await present([...found.values()]),has_more:false});
  }
  if(b.action==='list'){
   must(manager||partner,'FORBIDDEN',403);const page=Math.max(0,Math.min(10000,Math.floor(Number(b.page)||0)));
   let q=db.from('domestic_parcels').select('*').order('created_at',{ascending:false}).order('id').range(page*50,page*50+49);
   if(b.carrier){must(CARRIERS[b.carrier],'INVALID_CARRIER');q=q.eq('carrier',b.carrier)}
   const rows=dbResult(await q);return json(200,{parcels:await present(rows),has_more:rows.length===50});
  }
  if(b.action==='cargo_search'){
   must(operator,'FORBIDDEN',403);const q=text(b.query,50);must(q.length>=2,'SEARCH_TOO_SHORT');
   must(/^[A-Za-z0-9./_-]+$/.test(q),'INVALID_STATEMENT');
   const found=new Map<number,any>();
   for(const field of ['invoice_number','box_number']){
    const rows=dbResult(await db.from('shipments').select('id,box_number,invoice_number,receipt_number,route,shipment_year,voyage,consignee_name,consignee_phone').is('deleted_at',null).is('deletion_requested_at',null).ilike(field,'%'+q.replace(/_/g,'\\_')+'%').order('id',{ascending:false}).limit(30));
    for(const row of rows)found.set(row.id,row);
   }
   return json(200,{cargo:[...found.values()].sort((a,b)=>b.id-a.id).slice(0,30)});
  }
  must(operator,'FORBIDDEN',403);
  if(['delete','remove_photo'].includes(b.action)){
   must(b.confirmed===true,'REVIEW_REQUIRED');
   const targets=b.action==='delete'?[{id:b.id,updated_at:b.updated_at}]:b.parcels;
   must(Array.isArray(targets)&&targets.length>0&&targets.length<=1000&&targets.every((r:any)=>uuid(r.id)&&typeof r.updated_at==='string'&&!Number.isNaN(Date.parse(r.updated_at)))&&new Set(targets.map((r:any)=>r.id)).size===targets.length,'INVALID_REQUEST');
   const photo=b.action==='remove_photo'?text(b.photo_path,1024):null;
   if(b.action==='remove_photo')must(photo,'PHOTO_NOT_FOUND');
   const result=await db.rpc('manage_domestic_parcels',{p_owner:user.id,p_action:b.action,p_parcels:targets,p_photo_path:photo});
   if(result.error){const code=result.error.message;throw new ApiError(code==='FORBIDDEN'?403:code==='NOT_FOUND'?404:code==='RECORD_CHANGED'?409:400,['FORBIDDEN','NOT_FOUND','RECORD_CHANGED','PHOTO_NOT_FOUND','INVALID_REQUEST'].includes(code)?code:'DATABASE_ERROR');}
   return json(200,{deleted_ids:result.data.deleted_ids,parcels:await serializeRows(result.data.parcels)});
  }
  if(b.action==='save_batch'){
   must(Array.isArray(b.waybills)&&b.waybills.length>=1&&b.waybills.length<=50,'INVALID_BATCH');
   const entries=b.waybills.map((w:any)=>{must(w&&CARRIERS[w.carrier],'INVALID_CARRIER');return {carrier:w.carrier,tracking_number:trackingNumber(w.tracking_number)};});
   must(new Set(entries.map((w:any)=>w.carrier+':'+w.tracking_number)).size===entries.length,'DUPLICATE_TRACKING',409);
   const base=await linkValues(b),photos=await uploadPhotos(b);
   const values=entries.map((w:any)=>({...base,...w,id:crypto.randomUUID(),photo_paths:photos.paths,photo_path:photos.paths[0]??null,created_by:user.id}));
   // One PostgREST array insert is a single database transaction: all rows or none.
   const result=await db.from('domestic_parcels').insert(values).select('*');
   if(result.error){if(photos.created.length)await db.storage.from('domestic-waybills').remove(photos.created);dbResult(result);}
   return json(200,{parcels:await present(result.data),saved_count:result.data.length});
  }
  if(b.action==='save'){
   const id=b.id||crypto.randomUUID();must(uuid(id),'INVALID_ID');
   const old=b.id?dbResult(await db.from('domestic_parcels').select('*').eq('id',id).maybeSingle()):null;
   if(b.id){must(old,'NOT_FOUND',404);must(canManageParcel(profile,old),'FORBIDDEN',403);must(b.updated_at===old.updated_at,'RECORD_CHANGED',409);}
   const reference=old?.is_reference_photo===true;
   if(!reference)must(CARRIERS[b.carrier],'INVALID_CARRIER');
   const number=reference?null:trackingNumber(b.tracking_number);
   const value:any={...(await linkValues(b,old)),id,carrier:reference?null:b.carrier,tracking_number:number};
   if(reference)must(value.link_scope!=='standalone','INVALID_LINK_SCOPE');
   if(old&&!reference&&(old.carrier!==b.carrier||old.tracking_number!==number)){
    const events=(old.events??[]).filter((e:any)=>e.source==='staff');
    Object.assign(value,{events,status:events[0]?.status??'registered',origin:'',destination:'',checked_at:null,synced_at:null,sync_state:'never',sync_error:null});
   }
   const photos=await uploadPhotos(b,photoPaths(old??{}),id);
   value.photo_paths=photos.paths;value.photo_path=photos.paths[0]??null;
   const result=old?await db.from('domestic_parcels').update(value).eq('id',id).eq('updated_at',old.updated_at).select().maybeSingle():await db.from('domestic_parcels').insert({...value,created_by:user.id}).select().single();
   if(result.error||!result.data){if(photos.created.length)await db.storage.from('domestic-waybills').remove(photos.created);if(!result.error)throw new ApiError(409,'RECORD_CHANGED');dbResult(result);}
   return json(200,{parcel:(await present([result.data]))[0]});
  }
  if(b.action==='add_event'){
   must(uuid(b.id),'INVALID_ID');must(STATUSES.includes(b.status),'INVALID_STATUS');
   const at=laoTimestamp(b.occurred_at);must(at&&new Date(at).getTime()<=Date.now()+300000,'INVALID_DATE');
   const description=text(b.description,1200),location=text(b.location,240);must(description,'DESCRIPTION_REQUIRED');
   const old=dbResult(await db.from('domestic_parcels').select('*').eq('id',b.id).maybeSingle());must(old,'NOT_FOUND',404);must(!old.is_reference_photo,'INVALID_ACTION');must(canManageParcel(profile,old),'FORBIDDEN',403);must(old.updated_at===b.updated_at,'RECORD_CHANGED',409);
   const event={key:'manual:'+crypto.randomUUID(),occurred_at:at,location,description,status:b.status,source:'staff'};
   const events=mergeEvents(old.events,[event]);const result=dbResult(await db.from('domestic_parcels').update({events,status:events[0].status,updated_at:new Date().toISOString(),updated_by:user.id}).eq('id',b.id).eq('updated_at',old.updated_at).select().maybeSingle());must(result,'RECORD_CHANGED',409);
   return json(200,{parcel:(await serializeRows([result]))[0]});
  }
  return json(400,{error:'INVALID_ACTION'});
 }catch(e){const code=(e as Error).message;if(e instanceof ApiError)return json(e.status,{error:code});if(code==='FILE_TOO_LARGE')return json(413,{error:code});if(['INVALID_TRACKING','INVALID_STATEMENT','INVALID_REFERENCE','INVALID_IMAGE','TOO_MANY_PHOTOS'].includes(code))return json(400,{error:code});console.error('domestic-tracking request failed:',e instanceof Error?e.name:'error');return json(500,{error:'REQUEST_FAILED'})}
});

