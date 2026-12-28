import test from 'node:test';
import assert from 'node:assert/strict';
import {recoverConcurrentBaseDownload} from './concurrent-base-download.mjs';

function fixture(options={}) {
  const name='TEST_2030_V00_SHIPMENTS.xlsx', path='base/test/committed_'+name;
  const conflict=Error('BASE_UPLOAD_CHANGED_RETRY');
  const integrity={stored_download_verified:true,shared_formula_errors:0,freight_notices:{deadline_cells:0},
    excel_shared_formula_compatibility:{version:'shared'},package_integrity:{version:'package',package_errors:0},
    freight_minimum_version:'freight',discount_identity:{version:'discount'},prepaid_delivery:{version:1},
    template_styles:{approved_fonts:{version:'fonts'}}};
  const template={route_key:'test',active:true,file_name:name,storage_path:path,updated_at:'new',policy_summary:{
    automation_version:'layout',exporter_revision:'runtime',previous_storage_path:'base/test/original',
    validated_source_revision:4,integrity}};
  const state={route_key:'test',revision:4,completed_revision:4,exporter_revision:'runtime',status:'ready'};
  const request={route:'test',year:2030,voyage:'00',fileName:name,revision:4,previousPath:'base/test/original',
    version:'layout',exporterRevision:'runtime',period:'year-end',expected:structuredClone(integrity),conflict};
  const payload=new Blob(['official immutable workbook']);
  const copies=new Map(),removed=[],downloads=[];
  let reads=0;
  const admin={
    from(table){
      const q={select:()=>q,eq:()=>q,async single(){
        if(table==='shipment_excel_base_templates'){
          reads++; if(reads===2) options.beforeRecheck?.(template,state);
          return {data:template};
        }
        return {data:state};
      }};
      return q;
    },
    storage:{from(bucket){return {
      async download(key){
        downloads.push([bucket,key]);
        if(bucket==='shipment-excel-templates')return {data:payload};
        return {data:options.corruptCopy?new Blob(['different']):copies.get(key)};
      },
      async upload(key,blob,opts){assert.equal(bucket,'shipment-excel-exports');assert.equal(opts.upsert,false);copies.set(key,blob);return {};},
      async remove(keys){assert.equal(bucket,'shipment-excel-exports');for(const key of keys){assert.ok(copies.has(key));copies.delete(key);removed.push(key);}return {};}
    }}}
  };
  return {admin,request,template,state,conflict,payload,copies,removed,downloads};
}

test('same generation returns the actual committed bytes under an immutable export URL', async()=>{
 const x=fixture();const got=await recoverConcurrentBaseDownload(x.admin,x.request);
 assert.match(got.storage_path,/^test\/2030\/00\/.+_TEST_2030_V00_SHIPMENTS\.xlsx$/);
 assert.deepEqual(got.integrity,x.template.policy_summary.integrity);
 assert.equal(await x.copies.get(got.storage_path).text(),await x.payload.text());
 assert.deepEqual(x.downloads,[['shipment-excel-templates',x.template.storage_path],['shipment-excel-exports',got.storage_path]]);
 assert.equal(x.removed.length,0);
});

test('unknown transport errors, other voyages and a changed revision do not yield a file',async()=>{
 for(const alter of [
   x=>{x.request.voyage='01'},x=>{x.request.conflict=Error('network')},x=>{x.request.conflict=Error('BASE_INPUT_CHANGED_RETRY')},
   x=>{x.template.active=false},x=>{x.template.route_key='other'},x=>{x.template.file_name='different.xlsx'},
   x=>{x.template.policy_summary.previous_storage_path='manual upload'},x=>{x.template.storage_path='base/other/wrong.xlsx'},
   x=>{x.state.revision=5},x=>{x.state.completed_revision=3},x=>{x.state.status='running'},
   x=>{x.template.policy_summary.validated_source_revision=3},x=>{x.state.exporter_revision='different'},
   x=>{x.template.policy_summary.integrity.stored_download_verified=false},
   x=>{x.template.policy_summary.integrity.package_integrity.package_errors=1},
   x=>{x.template.policy_summary.integrity.excel_shared_formula_compatibility.version='older'}
 ]){
  const x=fixture();alter(x);
  await assert.rejects(recoverConcurrentBaseDownload(x.admin,x.request));assert.equal(x.downloads.length,0);
 }
});

test('a new revision or replacement during copying removes only the new export',async()=>{
 for(const alter of [
   (template,state)=>{state.revision=5;state.status='pending'},
   template=>{template.storage_path='base/test/newer_'+template.file_name;template.updated_at='newer'},
   template=>{template.updated_at='different'}
 ]){
  const x=fixture({beforeRecheck:alter});await assert.rejects(recoverConcurrentBaseDownload(x.admin,x.request));
  assert.equal(x.copies.size,0);assert.equal(x.removed.length,1);
 }
});

test('an invalid recorded digest or a corrupt export copy is rejected',async()=>{
 const x=fixture();x.template.policy_summary.integrity.lightweight_release={sha256:'invalid'};
 await assert.rejects(recoverConcurrentBaseDownload(x.admin,x.request));assert.equal(x.copies.size,0);
 const y=fixture({corruptCopy:true});await assert.rejects(recoverConcurrentBaseDownload(y.admin,y.request));
 assert.equal(y.copies.size,0);assert.equal(y.removed.length,1);
});

import {exportBaseDuringVersionCheck} from './concurrent-base-download.mjs';

function versionCheck(options={}){
 const x=fixture(options), route='kr_la_sea',p=x.template.policy_summary;
 x.request.route=route;x.template.route_key=route;x.state.route_key=route;
 x.template.storage_path='base/'+route+'/original_'+x.request.fileName;
 x.state.status='error';x.request.worker=false;x.request.exporterRevision='next-build';
 p.validated_at='2030-01-01T12:00:00.000001+00:00';x.template.updated_at='2030-01-01T12:00:00.000001Z';
 p.integrity.receipt_base_maintenance={version:3,canonical_registry:{version:1,customer_count:2},unified_recipient:'already-v5',
   receipt_paste:'already-v3',presentation:{version:'sea-repair'}};
 x.request.versions={shared:'shared',package:'package',freight:'freight',discount:'discount',fonts:'fonts',seaPresentation:'sea-repair'};
 return x;
}
test('a checked, current SEA register can be served during a release-only check',async()=>{
 const x=versionCheck();const got=await exportBaseDuringVersionCheck(x.admin,x.request,x.template,x.state);
 assert.ok(got.storage_path);assert.equal(await x.copies.get(got.storage_path).text(),await x.payload.text());
});
test('a different source revision, newer manual upload, stale format, wrong route, or worker requires regeneration',async()=>{
 for(const mutate of [
  x=>{x.state.revision++;x.request.revision=x.state.revision},x=>{x.template.updated_at='2030-01-01T12:00:00.000002Z'},
  x=>{x.request.worker=true},x=>{x.request.route='other'},x=>{x.request.voyage='01'},
  x=>{x.state.exporter_revision=x.request.exporterRevision},x=>{x.template.policy_summary.integrity.receipt_base_maintenance.unified_recipient='already-v4'},
  x=>{x.template.policy_summary.integrity.package_integrity.package_errors=1},
  x=>{x.template.policy_summary.integrity.freight_notices={deadline_cells:1,period:'out of date'}}
 ]){
   const x=versionCheck();mutate(x);
   assert.equal(await exportBaseDuringVersionCheck(x.admin,x.request,x.template,x.state),null);assert.equal(x.downloads.length,0);
 }
});
test('a real DB revision committed while serving a release-only check cannot escape via the retry',async()=>{
 const x=versionCheck();const prior=x.admin.from.bind(x.admin);
 x.admin.from=table=>{x.state.revision=5;x.state.status='pending';return prior(table);};
 await assert.rejects(exportBaseDuringVersionCheck(x.admin,x.request,x.template,x.state));assert.equal(x.copies.size,0);
});
