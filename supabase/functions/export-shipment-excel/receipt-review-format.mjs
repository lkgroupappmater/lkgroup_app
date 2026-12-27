import {appendChildren, childContainer, nameAfter, validationAfter} from './customer-validation.mjs';

const encoder = new TextEncoder();
const decoder = new TextDecoder();
const colors = new Map([
  ['노랑', 'FFFFFF00'], ['주황', 'FFF4B183'], ['초록', 'FFA9D18E'],
  ['파랑', 'FF9DC3E6'], ['보라', 'FFCCB1E3'],
]);
const marker = 'LKBoxReview';
const validationTitle = '확인 표시색';
const formatAfter = new Set(['conditionalFormatting', 'dataValidations', ...validationAfter]);
const attr = (tag, key) => tag.match(new RegExp(`\\s${key}="([^"]*)"`))?.[1];

function fillStyles(files) {
  const path = 'xl/styles.xml';
  let styles = decoder.decode(files[path]);
  const section = styles.match(/<dxfs\b[^>]*?(?:\/>|>[\s\S]*?<\/dxfs>)/)?.[0];
  const entries = [...(section || '').matchAll(/<dxf\b[^>]*?(?:\/>|>[\s\S]*?<\/dxf>)/g)].map(m => m[0]);
  const ids = new Map();
  for (const [label, rgb] of colors) {
    const fill = `<dxf><fill><patternFill patternType="solid"><fgColor rgb="${rgb}"/><bgColor rgb="${rgb}"/></patternFill></fill></dxf>`;
    let id = entries.indexOf(fill);
    if (id < 0) { id = entries.length; entries.push(fill); }
    ids.set(label, id);
  }
  const replacement = `<dxfs count="${entries.length}">${entries.join('')}</dxfs>`;
  if (section !== replacement) {
    if (section) styles = styles.replace(section, () => replacement);
    else {
      // Find the end of the style tables before looking for later top-level tags.
      // A font/format can itself contain an extLst.
      const prior = [...styles.matchAll(/<(?:cellStyles|cellXfs|cellStyleXfs|borders|fills|fonts|numFmts)\b[^>]*\/>|<\/(?:cellStyles|cellXfs|cellStyleXfs|borders|fills|fonts|numFmts)>/g)].at(-1);
      const start = prior ? prior.index + prior[0].length : styles.indexOf('>', styles.indexOf('<styleSheet')) + 1;
      styles = styles.slice(0, start) + replacement + styles.slice(start);
    }
    files[path] = encoder.encode(styles);
  }
  return ids;
}

// Excel 2007-compatible conditional formats use a workbook-scoped name to
// read a different sheet. Never mask an existing workbook or local name.
function boxLookupName(files, cargoName, first, last) {
  const path = 'xl/workbook.xml';
  const xml = decoder.decode(files[path]);
  const slot = childContainer(xml, 'workbook', 'definedNames', nameAfter);
  if (!slot) throw Error('Excel workbook name insertion point missing');
  const entries = [...(slot.body || '').matchAll(/<definedName\b([^>]*?)>([^<]*)<\/definedName>/g)];
  const range = `'${cargoName.replaceAll("'", "''")}'!$B$${first}:$BN$${last}`;
  let name = `${marker}Boxes`;
  for (let suffix = 2; ; suffix++) {
    const matches = entries.filter(m => attr(' '+m[1], 'name')?.toLowerCase() === name.toLowerCase());
    if (!matches.length) break;
    const old = matches[0];
    if (matches.length === 1 && attr(old[0], 'comment') === marker && !attr(old[0], 'localSheetId')) {
      if (old[2] !== range) files[path] = encoder.encode(xml.replace(old[0], () => old[0].replace('>'+old[2]+'<', '>'+range+'<')));
      return name;
    }
    name = `${marker}Boxes_${suffix}`;
  }
  const entry = `<definedName name="${name}" comment="${marker}" hidden="1">${range}</definedName>`;
  files[path] = encoder.encode(appendChildren(xml, slot, 'definedNames', entry));
  return name;
}

function applyValidation(xml, first, last) {
  const slot = childContainer(xml, 'worksheet', 'dataValidations', validationAfter);
  if (!slot) throw Error('Excel cargo validation insertion point missing');
  const oldRules = (slot.body || '').replace(/<dataValidation\b[^>]*?(?:\/>|>[\s\S]*?<\/dataValidation>)/g, rule =>
    attr(rule, 'promptTitle') === validationTitle && /^BM\d+:BM\d+$/.test(attr(rule, 'sqref')) ? '' : rule);
  const list = ['자동', '표시 없음', ...colors.keys()].join(',');
  const rule = `<dataValidation type="list" allowBlank="1" showInputMessage="1" showErrorMessage="1" promptTitle="${validationTitle}" prompt="빈칸 또는 자동은 확인이 필요한 박스만 노랑으로 표시합니다. 표시 없음이나 다른 색을 선택할 수 있습니다." sqref="BM${first}:BM${last}"><formula1>"${list}"</formula1></dataValidation>`;
  const count = (oldRules.match(/<dataValidation\b/g) || []).length + 1;
  return appendChildren(xml, {...slot, body:oldRules}, 'dataValidations', rule, count);
}

function applyFormats(xml, ranges, ids) {
  // Excel may remove XML comments or merge rule blocks on save. The formula
  // marker survives a round trip and lets us replace only our own rules.
  xml = xml.replace(/<conditionalFormatting\b[^>]*>[\s\S]*?<\/conditionalFormatting>/g, block => {
    const rest = block.replace(/<cfRule\b[^>]*?(?:\/>|>[\s\S]*?<\/cfRule>)/g, rule => rule.includes(`N("${marker}")`) || rule.includes(`N(&quot;${marker}&quot;)`) ? '' : rule);
    return /<cfRule\b/.test(rest) ? rest : '';
  });
  const total = ranges.length * ids.size;
  const priority = /(<(?:[\w.-]+:)?cfRule\b[^>]*?\spriority=")(\d+)(")/g;
  const min = [...xml.matchAll(priority)].reduce((n,m) => Math.min(n, Number(m[2])), Infinity);
  if (min <= total) xml = xml.replace(priority, (_,a,n,b) => a + (Number(n)+total+1-min) + b);
  let next = 1;
  const blocks = ranges.map(({ref, value}) => {
    const rules = [...ids].map(([label, id]) => `<cfRule type="expression" priority="${next++}" dxfId="${id}"><formula>AND(${value}="${label}",N("${marker}")=0)</formula></cfRule>`).join('');
    return `<conditionalFormatting sqref="${ref}">${rules}</conditionalFormatting>`;
  }).join('');
  const slot = childContainer(xml, 'worksheet', '__insert__', formatAfter);
  if (!slot) throw Error('Excel conditional formatting insertion point missing');
  return xml.slice(0, slot.start) + blocks + xml.slice(slot.start);
}

function zonePairs(xml, strings) {
  const pairs = new Map();
  let bottom = 0;
  // The No/Zone heading repeats on every printed page. Discover pairs from
  // their labels so column and page offsets are not part of the data model.
  for (const row of xml.matchAll(/<row\b[^>]*?\br="(\d+)"[^>]*>[\s\S]*?<\/row>/g)) {
    const r = Number(row[1]);
    bottom = Math.max(bottom, r);
    let prior = null;
    for (const [cell] of row[0].matchAll(/<c\b[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g)) {
      const column = attr(cell, 'r')?.match(/^[A-Z]+/)?.[0];
      const text = attr(cell, 't') === 's' ? strings[Number(cell.match(/<v>(\d+)<\/v>/)?.[1])] : cell.match(/<(?:t|v)(?:\s[^>]*?)?>([^<]+)</)?.[1];
      if (/^(zone|구역)$/i.test(text?.trim() || '') && prior && column) {
        const pair = pairs.get(prior) || {number:prior, zone:column, headers:[]};
        pair.headers.push(r);
        pairs.set(prior, pair);
      }
      prior = /^(no\.?|번호|박스\s*번호)$/i.test(text?.trim() || '') ? column : null;
    }
  }
  return [...pairs.values()].map(({number, zone, headers}) => {
    const ref = headers.map((header, i) => {
      const last = i+1 < headers.length ? headers[i+1]-1 : bottom;
      return header < last ? `${number}${header+1}:${zone}${last}` : '';
    }).filter(Boolean).join(' ');
    return {number, first:headers[0]+1, ref};
  }).filter(pair => pair.ref);
}

// The intake XML can exceed 10 MiB. Only unpack its small post-sheetData tail
// to install rules, leaving all source cells and their formatting byte-identical.
function formatCargoTail(data, intake, ids, first, last) {
  const end = encoder.encode('</sheetData>');
  let at = data.length;
  do {
    at = data.lastIndexOf(end[0], at-1);
    if (at < 0) throw Error('Excel cargo sheetData end missing');
    if (end.every((byte, i) => data[at+i] === byte)) break;
  } while (at > 0);
  const prefix = '<worksheet><sheetData/>';
  const tail = prefix + decoder.decode(data.subarray(at+end.length));
  const next = encoder.encode(applyValidation(applyFormats(tail, [intake], ids), first, last).slice(prefix.length));
  const bytes = new Uint8Array(at+end.length+next.length);
  bytes.set(data.subarray(0, at+end.length));
  bytes.set(next, at+end.length);
  return bytes;
}

export function applyReceiptReviewFormatting(files, {sheetPath}, {cargoStart=6, cargoLast=1005, cargoName='물품 입고 내역'}={}) {
  const cargo = sheetPath(files, cargoName);
  if (!files[cargo] || !files['xl/styles.xml'] || cargoLast < cargoStart) return;
  const ids = fillStyles(files);
  const intake = {ref:`A${cargoStart}:BM${cargoLast}`, value:`$BN${cargoStart}`};
  files[cargo] = formatCargoTail(files[cargo], intake, ids, cargoStart, cargoLast);
  const zone = sheetPath(files, '하역 Zone') || sheetPath(files, '하역 zone');
  if (!files[zone]) return;
  const xml = decoder.decode(files[zone]);
  const strings = [...decoder.decode(files['xl/sharedStrings.xml']).matchAll(/<si\b[^>]*>([\s\S]*?)<\/si>/g)].map(m => [...m[1].matchAll(/<t\b[^>]*>([^<]*)<\/t>/g)].map(t=>t[1]).join(''));
  const pairs = zonePairs(xml, strings);
  if (!pairs.length) return;
  const lookup = boxLookupName(files, cargoName, cargoStart, cargoLast);
  const ranges = pairs.map(({number, first, ref}) => ({
    ref,
    value:`IFERROR(IF(OR($${number}${first}="",$${number}${first}=0),"",VLOOKUP($${number}${first},${lookup},65,FALSE)),"")`,
  }));
  files[zone] = encoder.encode(applyFormats(xml, ranges, ids));
}
