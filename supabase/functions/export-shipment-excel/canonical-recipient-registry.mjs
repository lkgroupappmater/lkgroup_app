// Visible O:Q contains one current account per customer number. Existing A:N
// remain in place for VLOOKUP, historical names, individual phones and VBA.
const headers = ['원장 고객 번호', '원장 등록 이름', '원장 등록 연락처'];
const notes = [
  '고객 ID 목록',
  '고객 번호별 현재 등록 이름과 전체 연락처입니다.',
  '이전 이름과 번호는 추천 검색에 사용됩니다. 지불처가 다른 고객은 각각 표시됩니다.',
  '고객 정보 변경과 통합은 고객 관리에서 확인 후 반영하세요.',
];
const columns = ['O', 'P', 'Q'];
const widths = [19, 44, 60];
const previousCells = /<c\b(?=[^>]*\br="[OPQ]\d+")[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g;
const xml = value => String(value ?? '').replaceAll('&', '&amp;')
  .replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('\r', '&#13;');

function inlineCell(column, row, raw, style='') {
  return '<c r="' + column + row + '"' + style + ' t="inlineStr"><is><t xml:space="preserve">' +
    xml(raw) + '</t></is></c>';
}

function currentCustomers(customers) {
  if (!Array.isArray(customers)) throw Error('Missing canonical customer registry');
  const records = [], numbers = new Set();
  for (const customer of customers) {
    if (customer.active === false || customer.merged_into) continue;
    const no = Number(customer.customer_no);
    if (!Number.isSafeInteger(no) || no < 1 || numbers.has(no)) {
      throw Error('Invalid or duplicate canonical customer number');
    }
    numbers.add(no);
    records.push({no, name: customer.name ?? '', phone: customer.phone ?? ''});
  }
  return records.sort((a,b) => a.no - b.no);
}

function displayColumns(cols) {
  const hidden = cols.replace(/<col\b[^>]*\/>/g, tag => {
    const lo = Number(tag.match(/\bmin="(\d+)"/)?.[1]);
    const hi = Number(tag.match(/\bmax="(\d+)"/)?.[1]);
    if (lo >= 15 && hi <= 17) return '';
    if (!lo || !hi || hi > 14) throw Error('Unexpected customer registry columns');
    return tag.replace(/ hidden="[^"]*"/g, '').replace('/>', ' hidden="1"/>');
  });
  const visible = widths.map((w,i) => '<col min="'+(15+i)+'" max="'+(15+i)+'" width="'+w+'" customWidth="1"/>').join('');
  return '<cols>'+hidden+visible+'</cols>';
}

export function withCanonicalRecipientRegistry(worksheet, customers, {passive=false}={}) {
  const records = currentCustomers(customers), byNumber = new Map(records.map(x => [x.no,x]));
  const dim = /<dimension ref="A1:([A-Z]+)([0-9]+)"\/>/.exec(worksheet);
  if (!dim || !['N', 'Q'].includes(dim[1]) ||
      (dim[1] === 'Q' && !/<c r="O5"[^>]*><is><t[^>]*>원장 고객 번호<\/t><\/is><\/c>/.test(worksheet))) {
    throw Error('Unexpected generated customer registry layout');
  }
  if (!worksheet.includes('</cols>') || !worksheet.includes('<sheetData>') ||
      !/<autoFilter ref="[AO]5:[EQ]\d+"\/>/.test(worksheet)) throw Error('Generated customer registry is incomplete');
  const styleOf = ref => worksheet.match(new RegExp('<c r="'+ref+'"([^>]*)>'))?.[1]?.match(/ s="\d+"/)?.[0] ?? '';
  const titleStyle = styleOf('B1'), headerStyle = styleOf('B5'), bodyStyle = styleOf('B6');
  const last = 5 + records.length;
  const cells = r => {
    if (r >= 1 && r <= 4) return inlineCell('O', r, notes[r-1], titleStyle);
    if (r === 5) return headers.map((v,i) => inlineCell(columns[i], r, v, headerStyle)).join('');
    if (r > last) return '';
    const {no, name, phone} = records[r - 6];
    return '<c r="O' + r + '"' + bodyStyle + '><v>' + no + '</v></c>' +
      inlineCell('P', r, name, bodyStyle) + inlineCell('Q', r, phone, bodyStyle);
  };
  const makeRow = r => '<row r="' + r + '">' + cells(r) + '</row>';
  let result = worksheet.replace(dim[0], '<dimension ref="A1:Q' + Math.max(Number(dim[2]),last) + '"/>')
    .replace(/<cols>([\s\S]*?)<\/cols>/, (_tag, cols) => displayColumns(cols))
    .replace(/topLeftCell="[AO]6"/, 'topLeftCell="O6"')
    .replace(/<autoFilter ref="[AO]5:[EQ]\d+"\/>/, '<autoFilter ref="O5:Q'+Math.max(6,last)+'"/>')
    .replace(/<mergeCell ref="[BO]([1-4]):[EQ]\1"\/>/g, (_tag,r) => '<mergeCell ref="O'+r+':Q'+r+'"/>');
  return result.replace(/<sheetData>([\s\S]*?)<\/sheetData>/, (_data, rows) => {
    let next = 1;
    const existing = rows.replace(/(<row\b[^>]*\br="(\d+)"[^>]*>)([\s\S]*?)<\/row>/g,
      (_row, start, number, content) => {
        const r = Number(number);
        let missing = '';
        while (next < r && next <= last) missing += makeRow(next++);
        next = r + 1;
        let previous = content.replace(previousCells, '');
        if (passive && r >= 6) {
          // XLSX recommendation J reads M through its validated customer row.
          // Keep evidence G:L/N and protection intact, display the DB phone.
          const number = Number(previous.match(/<c r="I\d+"[^>]*><v>(\d+)<\/v><\/c>/)?.[1]);
          const account = byNumber.get(number);
          if (account) previous = previous.replace(/<c r="M\d+"([^>]*)>[\s\S]*?<\/c>/,
            (_cell,atts) => inlineCell('M',r,account.phone,atts.match(/ s="\d+"/)?.[0] ?? ''));
        }
        return missing + start + previous + cells(r) + '</row>';
      });
    let trailing = '';
    while (next <= last) trailing += makeRow(next++);
    return '<sheetData>' + existing + trailing + '</sheetData>';
  });
}

export function augmentCanonicalRegistry(files, customers, sheetPath) {
  const path = sheetPath(files, '고객 ID');
  if (!path || !files[path]) throw Error('Generated customer registry worksheet not found');
  const source = new TextDecoder().decode(files[path]);
  const result = withCanonicalRecipientRegistry(source, customers, {passive:!files['xl/vbaProject.bin']});
  if (source !== result) files[path] = new TextEncoder().encode(result);
}
