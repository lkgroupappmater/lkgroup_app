import {applyDiscountMatching} from './discount-workbook.mjs';
import {FREIGHT_MINIMUM_VERSION} from './freight-minimum.mjs';
import {normalizeExcelSharedFormulas} from './excel-shared-compatibility.mjs';
import {validateWorkbookFormulas} from './workbook-integrity.mjs';
import {consumeWorkbookFinalization} from './finalization-preparation.mjs';

export function prepareWorkbookFormulas(files,metadata){
 const prepared=consumeWorkbookFinalization(files);
 const seaBase=metadata?.route==='kr_la_sea' && metadata.voyage==='V00';
 const discount=applyDiscountMatching(files,{boundedHelper:seaBase});
 const sharedCompatibility=normalizeExcelSharedFormulas(files,{scanBytes:seaBase});
 const integrity={...validateWorkbookFormulas(files,{bounded:seaBase}),excel_shared_formula_compatibility:sharedCompatibility,discount_identity:discount,...(prepared.prepaidDelivery?{prepaid_delivery:prepared.prepaidDelivery}:{}),freight_minimum_version:FREIGHT_MINIMUM_VERSION,freight_minimum_changed:prepared.freightMinimumChanged};
 return {version:1,integrity,prepared};
}

export const seaContext='_lk_internal_checked_sea_formulas.json';
export function prepareSeaFormulas(files,metadata){
 if(metadata.route!=='kr_la_sea'||metadata.voyage!=='V00'||files[seaContext]||
    files['_lk_internal_identity_context.json']||files['_lk_internal_delivery_layout.xlsm']){
  throw Error('Invalid Sea BASE formula input.');
 }
 const checked=prepareWorkbookFormulas(files,metadata);
 files[seaContext]=new TextEncoder().encode(JSON.stringify(checked));
}
export function readSeaCheckedFormulas(files,metadata){
 if(metadata.route!=='kr_la_sea'||metadata.voyage!=='V00'||!files[seaContext])throw Error('Missing Sea BASE formula checks.');
 const checked=JSON.parse(new TextDecoder().decode(files[seaContext]));
 if(checked.version!==1||!checked.prepared||checked.integrity?.shared_formula_errors!==0||
    !(checked.integrity?.formula_count>0)||!checked.integrity?.excel_shared_formula_compatibility||
    !checked.integrity?.discount_identity)throw Error('Invalid Sea BASE formula checks.');
 delete files[seaContext];
 return checked;
}
