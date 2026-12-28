import {prepareWorkbookFormulas,readSeaCheckedFormulas} from './workbook-formula-checks.mjs';
import {finishTemplateStyleGuard} from './template-style-guard.mjs';
import {compactWorkbook,validateWorkbookPackage} from './workbook-package.mjs';
import {upgradeStatementMacros} from './statement-macros.mjs';
import {prepareReceiptBaseWorkbook} from './receipt-base-workbook.mjs';

function finishWorkbook(files:Record<string,Uint8Array>,metadata:any,{integrity,prepared}:any){
 const macro=upgradeStatementMacros(files);
 // Audit the installed entry point without returning contacts or module text.
 const customerSuggestions={
  vba:!!macro.workbook_events?.some((e:{source:string})=>e.source.includes('LK_CUSTOMER_SUGGESTIONS_V1')),
  lists:new TextDecoder().decode(files['xl/workbook.xml']).includes('LK_CUSTOMER_CHOICES_V1')
 };
 const compact=compactWorkbook(files);
 const templateStyles={...finishTemplateStyleGuard(files,{boundedHeaders:metadata?.route==='kr_la_sea'&&metadata.voyage==='V00'}),capture_stage:prepared.captureStage};
 // The template guard checks the incoming file first. The final pass has a
 // separate, narrowly matched reference profile for the Korean–Lao Sea BASE.
 const receiptBase=prepareReceiptBaseWorkbook(files,metadata);
 return {...integrity,...(receiptBase?{receipt_base_maintenance:receiptBase}:{}),customer_suggestions:customerSuggestions,base_compaction:{...compact,bulk_indexed:macro.present||false,save_refresh_optimized:macro.save_refresh_optimized||false},template_styles:templateStyles,calculation_chain_reset:prepared.calculationChain,package_integrity:validateWorkbookPackage(files)};
}

export function finalizeWorkbook(files:Record<string,Uint8Array>,metadata?:{route:string,voyage:string}){
 return finishWorkbook(files,metadata,prepareWorkbookFormulas(files,metadata));
}
export function finishSeaWorkbook(files:Record<string,Uint8Array>,metadata:{route:string,voyage:string}){
 return finishWorkbook(files,metadata,readSeaCheckedFormulas(files,metadata));
}
