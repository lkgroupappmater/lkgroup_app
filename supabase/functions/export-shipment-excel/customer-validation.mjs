// Non-macro workbooks use one reference-valued INDEX per validation. The
// recommendation formulas live on 신규 고객 ID, never in an input cell.
const enc = new TextEncoder(), dec = new TextDecoder('utf-8',{ignoreBOM:true});
const key = 'LK_CUSTOMER_CHOICES_V1';
const workbookPath = 'xl/workbook.xml';
const nameAfter = new Set('calcPr oleSize customWorkbookViews pivotCaches smartTagPr smartTagTypes webPublishing fileRecoveryPr webPublishObjects extLst'.split(' '));
const validationAfter = new Set('hyperlinks printOptions pageMargins pageSetup headerFooter rowBreaks colBreaks customProperties cellWatches ignoredErrors smartTags drawing legacyDrawing legacyDrawingHF picture oleObjects controls webPublishItems tableParts extLst'.split(' '));
const attr = (tag, name) => tag.match(new RegExp('\\s'+name+'\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')'))?.slice(1).find(x=>x!==undefined);
const unescape = s => s.replace(/&#(x[\da-f]+|\d+);/gi,(_,n)=>String.fromCodePoint(/^x/i.test(n)?parseInt(n.slice(1),16):Number(n)));

// Inspect direct children only. Skipping the complete sheetData avoids walking
// every cargo cell. Nested extLst or AlternateContent tags are not insertion points.
function container(xml, root, child, after) {
  const open = xml.match(new RegExp('<((?:[\\w.-]+:)?)'+root+'(?=[\\s>])[^>]*>'));
  if (!open) return null;
  const p = open[1], anchor = root === 'worksheet' ? 'sheetData' : 'sheets';
  const end = new RegExp('</'+p+anchor+'\\s*>|<'+p+anchor+'(?:\\s[^>]*?)?\\s*/>').exec(xml);
  if (!end) return null;
  const tags = /<!--[^]*?-->|<\?[^]*?\?>|<!\[CDATA\[[^]*?\]\]>|<(\/?)([\w:.-]+)(?:[^<>"']|"[^"]*"|'[^']*')*>/g;
  const from = tags.lastIndex = end.index + end[0].length;
  let depth = 0, start, header;
  for (let t; (t = tags.exec(xml));) {
    if (!t[2]) continue;
    const closing = !!t[1], self = /\/\s*>$/.test(t[0]);
    if (closing) depth--;
    if (depth === -1 && t[2] === p+root) return {p, start:t.index, end:t.index, from};
    if (depth === 0 && t[2] === p+child) {
      if (closing && header) return {p, start, end:tags.lastIndex, header, body:xml.slice(start+header.length,t.index), from};
      if (self) return {p, start:t.index, end:tags.lastIndex, header:t[0], body:'', from};
      start=t.index; header=t[0];
    } else if (!closing && depth===0 && t[2].startsWith(p) && after.has(t[2].slice(p.length))) {
      return {p, start:t.index, end:t.index, from};
    }
    if (!closing && !self) depth++;
  }
  return null;
}
function append(xml, slot, tag, extra, count) {
  const q=slot.p+tag;
  let header=slot.header?.replace(/\/\s*>$/,'>') ?? '<'+q+'>';
  if (count!==undefined) {
    const re=/(\scount\s*=\s*["'])\d+(["'])/;
    header=re.test(header) ? header.replace(re,(_,a,b)=>a+count+b) : header.slice(0,-1)+' count="'+count+'">';
  }
  return xml.slice(0,slot.start)+header+(slot.body||'')+extra+'</'+q+'>'+xml.slice(slot.end);
}

const col = s => [...s].reduce((n,c)=>n*26+c.charCodeAt(0)-64,0);
function rectangle(ref) {
  const parts=ref.replaceAll('$','').toUpperCase().split(':');
  if (parts.length>2) return null;
  const [a,b=a]=parts.map(s=>s.match(/^([A-Z]{0,3})(\d*)$/));
  if (!a || !b || (!a[1]&&!a[2]) || (!b[1]&&!b[2])) return null;
  const x=col(a[1])||1, y=col(b[1])||16384, r=Number(a[2])||1, s=Number(b[2])||1048576;
  return [Math.min(x,y),Math.min(r,s),Math.max(x,y),Math.max(r,s)];
}
const overlaps = (a,b) => !a || a[0]<=b[2] && b[0]<=a[2] && a[1]<=b[3] && b[1]<=a[3];
function occupied(xml) {
  const boxes=[];
  // Standard validations use an attribute. Excel 2010+ x14 rules put the
  // reference in an xm:sqref child instead. Unknown ranges fail closed.
  for (const m of xml.matchAll(/<((?:[\w.-]+:)?dataValidation)(?=[\s/>])([^>]*?)(?:\/\s*>|>([^]*?)<\/\1\s*>)/g)) {
    const ref=attr(m[2],'sqref') ?? m[3]?.match(/<(?:[\w.-]+:)?sqref\b[^>]*>([^<]*)</)?.[1];
    if (!ref?.trim()) return [null];
    for(const part of unescape(ref).trim().split(/\s+/)) boxes.push(rectangle(part));
  }
  return boxes;
}

function rangeName(slot, base, column, last, additions) {
  const formula="'신규 고객 ID'!$"+column+"$6:$"+column+"$"+last;
  const taken=new Map();
  for (const m of (slot.body||'').matchAll(/<((?:[\w.-]+:)?definedName)(?=[\s/>])([^>]*?)(?:\/\s*>|>([^]*?)<\/\1\s*>)/g)) {
    const k=unescape(attr(m[2],'name')||'').toLowerCase();
    // A local definition shadows a workbook name, even on a single spot sheet.
    const ours=attr(m[2],'comment')===key && attr(m[2],'localSheetId')===undefined && m[3]===formula;
    taken.set(k,ours && !taken.has(k));
  }
  for (let i=1; ; i++) {
    const candidate=base+(i===1?'':'_'+i), k=candidate.toLowerCase();
    if (taken.get(k)) return candidate;
    if (taken.has(k)) continue;
    additions.push('<'+slot.p+'definedName name="'+candidate+'" hidden="1" comment="'+key+'">'+formula+'</'+slot.p+'definedName>');
    return candidate;
  }
}

const fields = [
  ['nameRef','LKCSNames','I','고객명'],
  ['phoneRef','LKCSPhones','J','연락처']
];
const prompt='목록에서 선택하거나 직접 입력하세요. 붙여넣기로 목록이 사라지면 신규 고객 ID 시트의 I·J열을 확인하세요. 지불처가 다르거나 공용 번호라면 먼저 고객을 확인하세요.';

// Mutates only changed parts. Returns the number of new rules, not cell count.
export function attachCustomerChoices(files, mappings, last) {
  if (!files[workbookPath] || !Number.isInteger(last) || last<6 || last>1048576) return 0;
  const wb=dec.decode(files[workbookPath]), names=container(wb,'workbook','definedNames',nameAfter);
  if (!names || !/<(?:[\w.-]+:)?sheet\s[^>]*\bname\s*=\s*["']신규 고객 ID["']/.test(wb)) return 0;
  const groups=new Map(), additions=[], used=new Map(), writes=new Map();
  for (const item of mappings) {
    if (!files[item.path] || (item.row!=null && (!Number.isInteger(item.row) || item.row<6 || item.row>last))) continue;
    if (!groups.has(item.path)) groups.set(item.path,[]);
    groups.get(item.path).push(item);
  }
  let total=0;
  for (const [path,items] of groups) {
    const xml=dec.decode(files[path]), slot=container(xml,'worksheet','dataValidations',validationAfter);
    if (!slot) continue;
    const boxes=occupied(xml.slice(slot.from)), rules=[], p=slot.p;
    for (const item of items) for (const [field,base,column,label] of fields) {
      const ref=item[field];
      if(typeof ref!=='string' || !/^[A-Z]{1,3}[1-9]\d{0,6}(?::[A-Z]{1,3}[1-9]\d{0,6})?$/.test(ref)) continue;
      const box=rectangle(ref);
      if (!box || box[0]!==box[2] || box[2]>16384 || box[3]>1048576 || boxes.some(existing=>overlaps(existing,box))) continue;
      if (item.row==null && (box[1]<6 || box[3]>last)) continue;
      if (!used.has(field)) used.set(field,rangeName(names,base,column,last,additions));
      const index=item.row==null?'ROW()-5':String(item.row-5);
      const formula='INDEX('+used.get(field)+','+index+')';
      rules.push('<'+p+'dataValidation type="list" allowBlank="1" showDropDown="0" showInputMessage="1" showErrorMessage="0" promptTitle="'+label+' 추천" prompt="'+prompt+'" sqref="'+ref+'"><'+p+'formula1>'+formula+'</'+p+'formula1></'+p+'dataValidation>');
      boxes.push(box);
    }
    if (!rules.length) continue;
    const prior=(slot.body||'').match(/<(?:[\w.-]+:)?dataValidation(?=[\s/>])/g)?.length||0;
    writes.set(path,enc.encode(append(xml,slot,'dataValidations',rules.join(''),prior+rules.length)));
    total+=rules.length;
  }
  if (additions.length) writes.set(workbookPath,enc.encode(append(wb,names,'definedNames',additions.join(''))));
  for (const [path,bytes] of writes) files[path]=bytes;
  return total;
}

export {container as childContainer, append as appendChildren, nameAfter, validationAfter};
