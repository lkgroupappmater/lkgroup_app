// All review columns follow the existing identity helpers. Only BM is editable.
// BP/BQ snapshots expire on an E/F edit, including when a user disables macros.
export const receiptReviewColors = ['노랑', '주황', '초록', '파랑', '보라'];
const explicit = new Set(['표시 없음', ...receiptReviewColors]);
export function receiptReviewInputs(shipment, name, phone) {
  if (!shipment) return {};
  const signature = String(name).length + '|' + name + '|' + phone;
  const override = explicit.has(shipment.receipt_review_override) ? shipment.receipt_review_override : '';
  const recovered = /^\s*(?:(?:히\s*)?수취인|수신인)\s*불명\s*[/／]\s*\S/u.test(name);
  const flagged = !shipment.recipient_unknown_confirmed_at && (shipment.manual_uncertain || !recovered && shipment.recipient_unknown);
  const decision = shipment.receipt_review_suggested;
  return {BM:override, BP:decision==null?'':(decision?'Y':'N')+signature, BQ:flagged || (!name && !phone) ? signature : ''};
}
const sub = (expr, from, to) => `SUBSTITUTE(${expr},${from},${to})`;
const literals = (ref, values) => values.map(v => `${ref}="${v}"`).join(',');
function phoneArray(raw) {
  const count = `1+LEN(${raw})-LEN(SUBSTITUTE(${raw},"/",""))`;
  const indexes = `ROW($A$1:INDEX($A$1:$A$32767,${count}))`;
  return `TRIM(MID(SUBSTITUTE(${raw},"/",REPT(" ",LEN(${raw}))),1+(${indexes}-1)*LEN(${raw}),LEN(${raw})))`;
}
// The registry supplies slash-delimited full numbers for a single, unambiguous
// customer. Reordering valid local/international numbers never changes the owner.
export function registeredPhoneListMatch(raw, registered) {
  const token=phoneArray(raw);
  return `IF(ISERROR(FIND("/",${raw})),FALSE,IFERROR(SUMPRODUCT(--(${token}<>""),--ISERROR(FIND("/"&${token}&"/",${registered})))=0,FALSE))`;
}
export function receiptReviewFormulas(r, registryLast, passive, includeShared=true) {
  const name = 'BA' + r, raw = 'BR' + r, override = 'BM' + r;
  const head = `LEFT(BS${r},FIND("/",BS${r}&"/")-1)`;
  const next = `MID(BS${r},FIND("/",BS${r}&"/")+1,32767)`;
  const prefixes = ['수취인불명','히수취인불명','수신인불명','비엔티엔픽업','시내픽업','운임따로지불'];
  const actual = 'BT' + r;
  const signature = `LEN(E${r}&"")&"|"&E${r}&"|"&F${r}`;
  const bp = 'BP' + r;
  const idRange = c => `'고객 ID'!$${c}$6:$${c}$${registryLast}`;
  // MATCH/COUNTIF interpret a literal name containing ~, * or ? as a pattern.
  const lookupName = `SUBSTITUTE(SUBSTITUTE(SUBSTITUTE(${name},"~","~~"),"*","~*"),"?","~?")`;
  const proposed = c => `'신규 고객 ID'!${c}${r}`;
  const registered = `INDEX(${idRange('N')},MATCH(${lookupName},${idRange('K')},0))`;
  const multi = registeredPhoneListMatch(raw,registered);
  const fallback = registryLast < 6 ? 'FALSE' : passive ?
    `AND(${proposed('K')}<>"",NOT(OR(AND(${proposed('I')}<>"",E${r}=${proposed('I')}),AND(${proposed('J')}<>"",F${r}=${proposed('J')}))))` :
    `IF(OR(BC${r}>0,${name}=""),FALSE,IF(OR(${multi},COUNTIFS(${idRange('K')},${lookupName},${idRange('L')},BB${r})>0),FALSE,OR(COUNTIF(${idRange('K')},${lookupName})>0,COUNTIF(${idRange('L')},BB${r})>0)))`;
  const pending = `IFERROR(IF(MID(${bp},2,32767)=(${signature}),--(LEFT(${bp},1)="Y"),--(${fallback})),0)`;

  if(!includeShared)return {BO:pending};
  let phones = 'F' + r + '&""';
  for (const token of ['" "', '"-"', '"("', '")"', '"+"', '"."', 'CHAR(9)', 'CHAR(160)', '"　"']) phones = sub(phones, token, '""');
  for (const token of ['","', '";"', '"|"', '"／"', 'CHAR(10)', 'CHAR(13)']) phones = sub(phones, token, '"/"');
  let other = sub(raw, '"/"', '""');
  for (let digit = 0; digit <= 9; digit++) other = sub(other, '"'+digit+'"', '""');
  const validToken = p => `(LEN(${p})>=7)*(LEN(${p})<=15)*(${p}<>REPT(LEFT(${p},1),LEN(${p})))`;
  // Use nonvolatile, bounded token enumeration only when a cell has multiple contacts.
  const token = phoneArray(raw);
  const phoneOK = `IF(${other}<>"",FALSE,IF(ISERROR(FIND("/",${raw})),${validToken(raw)},SUMPRODUCT(${validToken(token)})>0))`;
  const exact = ['미상','불명','na','none'];
  const marked = ['히수취인불명','수취인불명','수신인불명','기호포함이름','불확실','미확인','unknown','unidentified'];
  const unknown = `OR(${actual}="",${literals(actual,exact)},BS${r}="n/a",${['?','*','#','？','＊'].map(t=>`ISNUMBER(FIND("${t}",${actual}))`).join(',')},${marked.map(t=>`LEFT(${actual},${t.length})="${t}"`).join(',')},NOT(${phoneOK}),BQ${r}=(${signature}))`;
  // B is pre-numbered. C:M carry actual receipt data. Formula-generated blanks
  // are excluded, and zero measurements alone are not sufficient evidence of goods.
  const populated = `OR(COUNTIF(C${r}:H${r},"?*")>0,COUNT(C${r}:F${r})>0,COUNTIF(I${r}:M${r},">0")>0,Q${r}<>"",BQ${r}=(${signature}))`;
  return {
    BR:phones,
    BS:`LOWER(SUBSTITUTE(SUBSTITUTE(SUBSTITUTE(SUBSTITUTE(CLEAN(E${r}&"")," ",""),CHAR(160),""),"　",""),"／","/"))`,
    BT:`IF(OR(${literals(head,prefixes)}),LEFT(${next},FIND("/",${next}&"/")-1),${head})`,
    BO:pending,
    BN:`IFERROR(IF(NOT(${populated}),"",IF(${override}="표시 없음","",IF(OR(${literals(override,receiptReviewColors)}),${override},IF(OR(BO${r}=1,${unknown}),"노랑","")))),"노랑")`,
  };
}
