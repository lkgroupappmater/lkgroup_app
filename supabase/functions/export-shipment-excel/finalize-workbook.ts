import {applyDiscountMatching} from './discount-workbook.mjs';
import {finishTemplateStyleGuard} from './template-style-guard.mjs';
import {FREIGHT_MINIMUM_VERSION} from './freight-minimum.mjs';
import {normalizeExcelSharedFormulas} from './excel-shared-compatibility.mjs';
import {validateWorkbookFormulas} from './workbook-integrity.mjs';
import {compactWorkbook,validateWorkbookPackage} from './workbook-package.mjs';
import {consumeWorkbookFinalization} from './finalization-preparation.mjs';
import {upgradeStatementMacros} from './statement-macros.mjs';
import {prepareReceiptBaseWorkbook} from './receipt-base-workbook.mjs';

export function finalizeWorkbook(files:Record<string,Uint8Array>,metadata?:{route:string,voyage:string}){
 const prepared=consumeWorkbookFinalization(files);
 const seaBase=metadata?.route==='kr_la_sea' && metadata.voyage==='V00';
 const discount=applyDiscountMatching(files,{boundedHelper:seaBase});
 const sharedCompatibility=normalizeExcelSharedFormulas(files,{scanBytes:seaBase});
 const integrity={...validateWorkbookFormulas(files),excel_shared_formula_compatibility:sharedCompatibility,discount_identity:discount,freight_minimum_version:FREIGHT_MINIMUM_VERSION,freight_minimum_changed:prepared.freightMinimumChanged};
 const macro=upgradeStatementMacros(files);
 // Audit the installed entry point without returning contacts or module text.
 const customerSuggestions={
  vba:!!macro.workbook_events?.some((e:{source:string})=>e.source.includes('LK_CUSTOMER_SUGGESTIONS_V1')),
  lists:new TextDecoder().decode(files['xl/workbook.xml']).includes('LK_CUSTOMER_CHOICES_V1')
 };
 const compact=compactWorkbook(files);
 const templateStyles={...finishTemplateStyleGuard(files),capture_stage:prepared.captureStage};
 const receiptBase=prepareReceiptBaseWorkbook(files,metadata);
 return {...integrity,...(receiptBase?{receipt_base_maintenance:receiptBase}:{}),customer_suggestions:customerSuggestions,base_compaction:{...compact,bulk_indexed:macro.present||false,save_refresh_optimized:macro.save_refresh_optimized||false},template_styles:templateStyles,calculation_chain_reset:prepared.calculationChain,package_integrity:validateWorkbookPackage(files)};
}
