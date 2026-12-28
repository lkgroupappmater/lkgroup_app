import {canReadBaseForExport} from './validated-base.mjs';

const templateFields = 'route_key,active,file_name,storage_path,updated_at,policy_summary';
const stateFields = 'route_key,revision,completed_revision,exporter_revision,status';
const sha256 = async blob => {
  const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer());
  return Array.from(new Uint8Array(digest), byte=>byte.toString(16).padStart(2,'0')).join('');
};

async function currentWinner(admin, request) {
  const {route,revision,previousPath,fileName,version,exporterRevision,period,expected} = request;
  const [base,queue] = await Promise.all([
    admin.from('shipment_excel_base_templates').select(templateFields).eq('route_key',route).eq('active',true).single(),
    admin.from('excel_base_sync_state').select(stateFields).eq('route_key',route).single()
  ]);
  if(base.error || queue.error) throw base.error || queue.error;
  const template=base.data, state=queue.data, policy=template?.policy_summary, integrity=policy?.integrity;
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
  const {route,year,voyage,fileName,conflict} = request;
  if(voyage!=='00' || conflict?.message!=='BASE_UPLOAD_CHANGED_RETRY')throw conflict;
  const winner=await currentWinner(admin,request);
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
    const latest=await currentWinner(admin,request);
    if(latest.storage_path!==winningPath || latest.updated_at!==winningTimestamp)throw conflict;
    return {storage_path:destination, integrity:latest.policy_summary.integrity};
  } catch(error) {
    // Only an acknowledged, newly inserted export owned by this request.
    await exports.remove([destination]).catch(()=>{});
    throw error;
  }
}
