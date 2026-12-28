// Only reuse a BASE whose saved bytes were verified against the current DB
// revision. Deployment IDs may differ when only download handling changed.
export function canReuseValidatedBase(template, sync, version, period) {
 const policy=template?.policy_summary, integrity=policy?.integrity;
 return Boolean(template?.storage_path && !template.storage_path.startsWith('database://') &&
  sync?.status==='ready' && Number(sync.revision)>0 &&
  Number(sync.completed_revision)===Number(sync.revision) &&
  policy?.automation_version===version &&
  (!period || (integrity?.freight_notices && (integrity.freight_notices.deadline_cells===0 || integrity.freight_notices.period===period))) &&
  Number(policy.validated_source_revision)===Number(sync.revision) &&
  integrity?.stored_download_verified===true && integrity.shared_formula_errors===0);
}

// A worker acquires a lease before calling the exporter. Only a file already
// validated against the exact, completed revision may use the format migration.
export function canReadBaseForExport(template,sync,version,period,worker,compatibilityVersion){
 const migrate=template?.policy_summary?.integrity?.excel_shared_formula_compatibility?.version!==compatibilityVersion;
 if(worker&&!migrate)return false;
 const state=migrate&&sync?.status==='running'?{...sync,status:'ready'}:sync;
 return canReuseValidatedBase(template,state,version,period);
}
