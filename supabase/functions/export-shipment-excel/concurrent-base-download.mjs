import {canReadBaseForExport} from './validated-base.mjs';

const templateFields = 'route_key,active,file_name,storage_path,updated_at,policy_summary';
const stateFields = 'route_key,revision,completed_revision,exporter_revision,status';
const sha256 = async blob => {
  const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer());
  return Array.from(new Uint8Array(digest), byte=>byte.toString(16).padStart(2,'0')).join('');
};

async function currentRecords(admin,route){
  const [base,queue] = await Promise.all([
    admin.from('shipment_excel_base_templates').select(templateFields).eq('route_key',route).eq('active',true).single(),
    admin.from('excel_base_sync_state').select(stateFields).eq('route_key',route).single()
  ]);
  if(base.error || queue.error) throw base.error || queue.error;
  return [base.data,queue.data];
}

async function currentWinner(admin, request) {
  const {route,revision,previousPath,fileName,version,exporterRevision,period,expected} = request;
  const [template,state]=await currentRecords(admin,route);
  const policy=template?.policy_summary, integrity=policy?.integrity;
  const shared=expected.excel_shared_formula_compatibility?.version;
  if(!template?.active || template.route_key!==route || state?.route_key!==route ||
      template.file_name!==fileName || !template.storage_path?.startsWith('base/'+route+'/') ||
      !template.storage_path.endsWith('_'+fileName) || template.storage_path===previousPath ||
      !template.updated_at || policy?.previous_storage_path!==previousPath ||
      !revision || String(state.revision)!==String(revision) || state.status!=='ready' ||
      state.exporter_revision!==exporterRevision || policy.exporter_revision!==exporterRevision ||
      !shared || integrity?.excel_shared_formula_compatibility?.version!==shared ||
      integrity?.package_integrity?.package_errors!==0 || !expected.package_integrity?.version ||
      integrity.package_integrity.version!==expected.package_integrity.version ||
      !expected.freight_minimum_version || integrity.freight_minimum_version!==expected.freight_minimum_version ||
      !expected.discount_identity?.version || integrity.discount_identity?.version!==expected.discount_identity.version ||
      integrity.prepaid_delivery?.version!==1 ||
      !(expected.approved_fonts??expected.template_styles?.approved_fonts)?.version ||
      (integrity.approved_fonts??integrity.template_styles?.approved_fonts)?.version!==(expected.approved_fonts??expected.template_styles?.approved_fonts)?.version ||
      !canReadBaseForExport(template,state,version,period,false,shared)) {
    throw request.conflict;
  }
  return template;
}

// A simultaneous publisher may already have committed this exact generation.
// Never serve its bytes across a revision change, manual upload or failed check.
export async function recoverConcurrentBaseDownload(admin, request) {
  const {voyage,conflict} = request;
  if(voyage!=='00' || conflict?.message!=='BASE_UPLOAD_CHANGED_RETRY')throw conflict;
  const winner=await currentWinner(admin,request);
  return copyRecheckedBase(admin,request,winner,()=>currentWinner(admin,request));
}

async function copyRecheckedBase(admin,request,winner,recheck) {
  const {route,year,fileName,conflict}=request;
  const winningPath=winner.storage_path, winningTimestamp=winner.updated_at;
  const official=await admin.storage.from('shipment-excel-templates').download(winningPath);
  if(official.error || !official.data?.size) throw official.error || Error('최신 BASE 원본 확인 실패');
  const digest=await sha256(official.data);
  const publishedDigest=winner.policy_summary.integrity.lightweight_release?.sha256;
  if(publishedDigest && digest!==publishedDigest)throw Error('최신 BASE 원본 해시 확인 실패');
  const destination=route+'/'+year+'/00/'+crypto.randomUUID()+'_'+fileName;
  const exports=admin.storage.from('shipment-excel-exports');
  const stored=await exports.upload(destination,official.data,{upsert:false,
    contentType:fileName.endsWith('.xlsm')?'application/vnd.ms-excel.sheet.macroEnabled.12':'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'});
  if(stored.error)throw stored.error;
  try {
    const copy=await exports.download(destination);
    if(copy.error || copy.data?.size!==official.data.size || await sha256(copy.data)!==digest){
      throw copy.error || Error('최신 BASE 다운로드 사본 해시 확인 실패');
    }
    const latest=await recheck();
    if(latest.storage_path!==winningPath || latest.updated_at!==winningTimestamp)throw conflict;
    return {storage_path:destination, integrity:latest.policy_summary.integrity};
  } catch(error) {
    // Only an acknowledged, newly inserted export owned by this request.
    await exports.remove([destination]).catch(()=>{});
    throw error;
  }
}

// While only the exporter release is being checked, the last completed source
// revision can still serve a human download. The worker always verifies the
// new build independently. A data/source change still requires full generation.
function isCurrentSeaArtifact(t,q,req) {
  const p=t?.policy_summary, i=p?.integrity, a=i?.receipt_base_maintenance, v=req.versions;
  // PostgREST JSON timestamps preserve microseconds. Account for alternate
  // UTC spellings without rounding to JavaScript's millisecond granularity.
  const stamp=x=>String(x??'').replace(' ','T').replace(/(?:\+00(?::00)?|Z)$/,'Z');
  return !!(req.route==='kr_la_sea' && req.voyage==='00' && !req.worker && t?.route_key===req.route &&
    t.active && q?.route_key===req.route && t.file_name===req.fileName &&
    t.storage_path?.startsWith('base/'+req.route+'/') && t.storage_path.endsWith('_'+req.fileName) &&
    p?.validated_at && stamp(p.validated_at)===stamp(t.updated_at) &&
    p.exporter_revision===q.exporter_revision && String(q.revision)===String(req.revision) &&
    i?.excel_shared_formula_compatibility?.version===v.shared &&
    i.package_integrity?.version===v.package && i.package_integrity.package_errors===0 &&
    i.freight_minimum_version===v.freight && i.discount_identity?.version===v.discount &&
    i.prepaid_delivery?.version===1 && (i.approved_fonts??i.template_styles?.approved_fonts)?.version===v.fonts &&
    a?.version===3 && a.canonical_registry?.version===1 && Number.isInteger(a.canonical_registry.customer_count) &&
    a.canonical_registry.customer_count>=0 && ['already-v5','upgraded-v4-to-v5'].includes(a.unified_recipient) &&
    ['already-v3','upgraded-v2-to-v3'].includes(a.receipt_paste) && a.presentation?.version===v.seaPresentation &&
    canReadBaseForExport(t,{...q,status:'ready'},req.version,req.period,false,v.shared));
}

export async function exportBaseDuringVersionCheck(admin,req,template,state){
  if(!['running','pending','error'].includes(state?.status) || !state.exporter_revision ||
      state.exporter_revision===req.exporterRevision || !isCurrentSeaArtifact(template,state,req))return null;
  const changed=Error('BASE가 변경되어 최신 원본을 확인할 수 없습니다. 다시 다운로드하세요.');
  const getCurrent=async()=>{
    const [current,queue]=await currentRecords(admin,req.route);
    if(!['running','pending','error','ready'].includes(queue?.status)||!isCurrentSeaArtifact(current,queue,req))throw changed;
    return current;
  };
  const request={...req,conflict:changed};
  try {return await copyRecheckedBase(admin,request,template,getCurrent);}
  catch(error) {
    if(error!==changed)throw error;
    // The current worker can finish and swap immutable paths during the copy.
    // One bounded re-read accepts that winner only for this same DB revision.
    return copyRecheckedBase(admin,request,await getCurrent(),getCurrent);
  }
}
