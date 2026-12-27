// The export handler supplies the authenticated route and voyage. Archived
// voyages retain their uploaded project and their original presentation.
import {readCompound,writeCompound,decompressVba,compressVba} from './statement-macros.mjs';
import {upgradeReceiptPasteProject} from './receipt-paste-v3.mjs';
import {upgradePartialRecipientProject} from './partial-recipient-v4.mjs';
import {repairSeaReferencePresentation} from './sea-reference-presentation.mjs';

const compound={readCompound,writeCompound,decompressVba,compressVba};
export function prepareReceiptBaseWorkbook(files,metadata){
 if(metadata?.voyage!=='V00'||!['kr_la_sea','kr_la_air'].includes(metadata.route))return null;
 if(Object.keys(files).some(k=>k.startsWith('_xmlsignatures/')))return {version:2,receipt_paste:'signed-workbook',partial_recipient:'signed-workbook'};
 const projectPath='xl/vbaProject.bin';
 const signed=Object.keys(files).some(k=>/vbaProjectSignature[^/]*\.bin$/i.test(k));
 const macro=signed?{changed:false,state:'signed-project'}:upgradeReceiptPasteProject(files[projectPath],compound,{preserveInvoiceBodyStyles:metadata.route==='kr_la_sea'});
 const canUpgrade=macro.state==='already-v3'||macro.state==='upgraded-v2-to-v3';
 const partial=canUpgrade?upgradePartialRecipientProject(macro.project,compound):{project:macro.project,changed:false,state:macro.state};
 if(macro.changed||partial.changed)files[projectPath]=partial.project;
 const presentation=metadata.route==='kr_la_sea'?repairSeaReferencePresentation(files,metadata.route):null;
 return {version:2,receipt_paste:macro.state,partial_recipient:partial.state,...(presentation?{presentation}:{})};
}
