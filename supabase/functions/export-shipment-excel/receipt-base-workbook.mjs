import {widenReceiptChoices,CHOICE_COLUMN_WIDTH} from './receipt-choice-display.mjs';
// The export handler supplies the authenticated route and voyage. Archived
// voyages retain their uploaded project and their original presentation.
import {readCompound,writeCompound,decompressVba,compressVba} from './statement-macros.mjs';
import {upgradeReceiptPasteProject} from './receipt-paste-v3.mjs';
import {upgradePartialRecipientProject} from './partial-recipient-v4.mjs';
import {upgradeUnifiedRecipientProject} from './unified-recipient-v5.mjs';
import {workbookSheetPath} from './finalization-preparation.mjs';
import {repairSeaReferencePresentation} from './sea-reference-presentation.mjs';

const compound={readCompound,writeCompound,decompressVba,compressVba};
export function prepareReceiptBaseWorkbook(files,metadata){
 if(metadata?.voyage!=='V00')return null;
 const registryPath=workbookSheetPath(files,'고객 ID');
 const registry=registryPath ? new TextDecoder().decode(files[registryPath]) : '';
 const filter=registry.match(/<autoFilter ref="O5:Q(\d+)"\/>/);
 const hasCanonical=!!filter && /<c r="O5"[^>]*><is><t[^>]*>원장 고객 번호<\/t><\/is><\/c>/.test(registry);
 const canonical=hasCanonical?{version:1,customer_count:(registry.match(/<c r="O\d+"[^>]*><v>\d+<\/v><\/c>/g)||[]).length}:null;
 if(!['kr_la_sea','kr_la_air'].includes(metadata.route))return canonical?{version:3,canonical_registry:canonical}:null;
 if(Object.keys(files).some(k=>k.startsWith('_xmlsignatures/')))return {version:2,receipt_paste:'signed-workbook',partial_recipient:'signed-workbook'};
 const projectPath='xl/vbaProject.bin';
 const signed=Object.keys(files).some(k=>/vbaProjectSignature[^/]*\.bin$/i.test(k));
 const macro=signed?{changed:false,state:'signed-project'}:upgradeReceiptPasteProject(files[projectPath],compound,{preserveInvoiceBodyStyles:metadata.route==='kr_la_sea'});
 const canUpgrade=macro.state==='already-v3'||macro.state==='upgraded-v2-to-v3';
 const partial=canUpgrade?upgradePartialRecipientProject(macro.project,compound):{project:macro.project,changed:false,state:macro.state};
 const knownPartial=partial.state==='already-v4'||partial.state==='upgraded-v3-to-v4';
 const unified=knownPartial&&hasCanonical?upgradeUnifiedRecipientProject(partial.project,compound):
   {project:partial.project,changed:false,state:knownPartial?'canonical-registry-absent':partial.state};
 if(macro.changed||partial.changed||unified.changed)files[projectPath]=unified.project;
 const presentation=metadata.route==='kr_la_sea'?repairSeaReferencePresentation(files,metadata.route):null;
 let choiceDisplay=null;
 if(unified.choice_display){
   const receiptPath=workbookSheetPath(files,'물품 입고 내역');
   if(receiptPath){
     const original=new TextDecoder().decode(files[receiptPath]);
     const widened=widenReceiptChoices(original);
     if(widened!==original)files[receiptPath]=new TextEncoder().encode(widened);
     choiceDisplay={version:1,min_column_width:CHOICE_COLUMN_WIDTH};
   }
 }
 return {version:3,...(choiceDisplay?{choice_display:choiceDisplay}:{}),receipt_paste:macro.state,partial_recipient:partial.state,unified_recipient:unified.state,...(canonical?{canonical_registry:canonical}:{}),...(presentation?{presentation}:{})};
}
