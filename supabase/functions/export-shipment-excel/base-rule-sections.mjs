import {deliverySheetIndex} from './shared-delivery-layout.mjs';

const decode = new TextDecoder();
const compact = value => value.toLowerCase().replace(/[\s,·ㆍ._/()\-]/g, '');
const split = new Map([['지방배송','province'],['시내배송','city'],['remark및특이사항','remark'],['명세서선공유','remark']]);
export const isCombinedDeliverySheet = name => ['시내지방배송','localdelivery','cityprovincedelivery'].includes(compact(name));

// Only authored input sheets can opt a BASE into sharing. Generated lookup
// sheets and references to delivery in freight tables are not input sections.
export function baseRuleInventory(files) {
  const forms = new Set();
  const sections = new Set();
  for (const {name,path} of deliverySheetIndex(files)) {
    if (!path || !files[path]) continue;
    const kind = split.get(compact(name));
    if (kind) { sections.add(kind); forms.add('separate'); }
    if (!isCombinedDeliverySheet(name)) continue;
    forms.add('combined');
    const shared = decode.decode(files['xl/sharedStrings.xml'] || new Uint8Array());
    const strings = [...shared.matchAll(/<si(?:\s[^>]*)?>([\s\S]*?)<\/si>/g)].map(m=>m[1].replace(/<[^>]+>/g,''));
    const xml = decode.decode(files[path]);
    const body = compact(xml.replace(/<c\b[^>]*\bt="s"[^>]*>\s*<v>(\d+)<\/v>\s*<\/c>/g, (_,i)=>strings[Number(i)] || '').replace(/<[^>]+>/g,' '));
    if (/지방배송고객|provincedeliverycustomer/.test(body)) sections.add('province');
    if (/시내배송고객|citydeliverycustomer/.test(body)) sections.add('city');
    if (/명세서선공[유개]고객|statementsharecustomer/.test(body)) sections.add('remark');
    // Older combined forms distinguish city/province on each numbered row.
    if (!sections.has('city') && !sections.has('province') && /배송업체|배송회사|localcompany|deliverycompany/.test(body) &&
        /전화|연락처|phone|tel/.test(body)) { sections.add('city'); sections.add('province'); }
  }
  return {sections:[...sections].sort(),forms:[...forms].sort()};
}

export const baseRuleSections = files => baseRuleInventory(files).sections;
