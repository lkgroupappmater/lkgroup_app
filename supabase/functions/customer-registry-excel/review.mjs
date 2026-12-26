// The grouping is a review aid. Only a target explicitly typed in column G can request a merge.
export const code = (n) => 'LK ' + String(n).padStart(4, '0');
const cleanName = (v) => v.normalize('NFC').replace(/\s/g, '').toLowerCase();
const cleanPhone = (v) => v.replace(/\D/g, '').replace(/^(?:00)?(?:856(?=\d{8,10}$)|82(?=\d{8,11}$))/, '0');
// Unknown is a shipment label, never evidence that two recipients are the same.
const marked = (v) => /수취인\s*불명/.test(v);
const forMatch = (v) => v.replace(/^\s*(?:히\s*)?수취인\s*불명(?:\s*\/\s*|$)/, '');
const tokens = (v, phone) => [
  ...new Set(
    (phone ? String(v || '') : forMatch(String(v || ''))).split(phone ? /[/,;\r\n]/ : '/')
      .map(phone ? cleanPhone : cleanName).filter((x) => x && (phone ? x.length >= 7 : !marked(x) && !/[?*＊？]/.test(x))),
  ),
];

export function candidates(rows) {
  const ordered = [...rows].sort((a, b) => a.customer_no - b.customer_no);
  const buckets = new Map();
  const work = ordered.map((c) => ({ c, related: new Map(), group: 0 }));
  function add(key, r) {
    if (!key) return;
    if (!buckets.has(key)) buckets.set(key, []);
    buckets.get(key).push(r);
  }
  for (const r of work) {
    for (const n of tokens(r.c.name, false)) add('n' + n, r);
    for (const p of tokens(r.c.phone, true)) add('p' + p, r);
  }
  const reasons = ['이름 일치', '연락처 일치', '유사 이름', '유사 번호', '번호 1~2자리 누락 의심'];
  // Only compare individual phone tokens within an exact name bucket.
  // A subsequence catches two non-adjacent omissions without guessing a new contact.
  function dropped(a, b) {
    if (a.length > b.length) [a, b] = [b, a];
    if (a.length < 6 || b.length < 8 || b.length > 15 || a.length === b.length || b.length - a.length > 2) return false;
    let i = 0;
    for (const digit of b) if (digit === a[i]) i++;
    return i === a.length;
  }
  function link(r, other, reason) {
    if (r === other) return;
    const no = other.c.customer_no;
    if (!r.related.has(no)) r.related.set(no, new Set());
    r.related.get(no).add(reason);
  }
  // Give exact name matches priority in the sort, then group shared contacts.
  for (const type of ['n', 'p']) {
    for (const [k, list] of buckets) {
      if (!k.startsWith(type) || list.length < 2) continue;
      const ref = list.find((r) => r.group)?.group || list[0].c.customer_no;
      for (const r of list) {
        if (!r.group) r.group = ref;
        for (const other of list) link(r, other, type === 'n' ? 0 : 1);
      }
    }
  }
  const phones = new Map(work.map((r) => [r.c.customer_no, [...new Set(
    String(r.c.phone || '').split(/[/,;|\r\n]/).filter(x => !/[?*＊？]/.test(x)).map(cleanPhone)
  )]]));
  for (const r of work) {
    const saved = phones.get(r.c.customer_no);
    for (const [no, flags] of r.related) {
      if (!flags.has(0) || flags.has(1)) continue;
      if (saved.some(a => phones.get(no).some(b => dropped(a,b)))) flags.add(4);
    }
  }
  // A single differing character in complete registered fields matches the review screen.
  // Index deletions to avoid comparing every customer with every other customer.
  for (const phone of [false, true]) {
    const seen = new Map();
    for (const r of work) {
      const v = phone ? cleanPhone(String(r.c.phone || '')) : cleanName(forMatch(r.c.name));
      if (!phone && /[?*＊？]/.test(v)) continue;
      if (v.length < (phone ? 8 : 2) || v.length > 160) continue;
      const keys = new Set([v]);
      for (let i = 0; i < v.length; i++) keys.add(v.slice(0, i) + v.slice(i + 1));
      const visited = new Set();
      for (const key of keys) {
        if (!seen.has(key)) seen.set(key, []);
        for (const other of seen.get(key)) {
          if (visited.has(other.r)) continue;
          visited.add(other.r);
          const a = other.v;
          if (a === v || Math.abs(a.length - v.length) > 1) continue;
          let i = 0;
          while (i < a.length && a[i] === v[i]) i++;
          if (a.slice(i + (a.length >= v.length ? 1 : 0)) !== v.slice(i + (a.length <= v.length ? 1 : 0))) {
            continue;
          }
          link(r, other.r, phone ? 3 : 2);
          link(other.r, r, phone ? 3 : 2);
          if (!r.group && !other.r.group) r.group = other.r.group = other.r.c.customer_no;
          else if (!r.group) r.group = other.r.group;
        }
        seen.get(key).push({ r, v });
      }
    }
  }
  return work.map(({ c, related, group }) => {
    const flags = new Set([...related.values()].flatMap((s) => [...s]));
    const notes = [...flags].sort().map((i) => reasons[i]);
    if (c.customer_no <= 2) notes.unshift('고정 ID · 통합 금지');
    if (marked(c.name)) notes.unshift('수취인 불명 이력');
    if (c.protected) notes.unshift('지불처 구분 주의');
    if (!cleanPhone(c.phone || '')) notes.push('번호 없음');
    if (c.mismatches) notes.push('연결 정보 불일치');
    const refs = [...related.keys()].sort((a, b) => a - b);
    return {
      ...c,
      group,
      rank: flags.has(0) ? 0 : flags.has(1) ? 1 : flags.size ? 2 : notes.length ? 3 : 4,
      remark: notes.join(' · '),
      related: refs.map(code).join(', '),
    };
  }).sort((a, b) => a.rank - b.rank || a.group - b.group || a.customer_no - b.customer_no);
}

const messages = {
  BAD_FILE: [
    '고객 ID 전용 .xlsx 파일과 열 순서를 확인해 주세요.',
    'Use the original Customer ID .xlsx file and column order.',
    'ກວດໄຟລ໌ .xlsx ສຳລັບ ID ລູກຄ້າ ແລະ ລຳດັບຖັນ.',
  ],
  TOO_BIG: [
    '파일 크기 한도를 넘었습니다. 고객 ID 엑셀을 다시 받아 주세요.',
    'File exceeds the limit. Download a fresh workbook.',
    'ໄຟລ໌ໃຫຍ່ເກີນໄປ. ດາວໂຫຼດອີກຄັ້ງ.',
  ],
  FORMULA: [
    '수식 대신 결과를 텍스트로 붙여넣으세요.',
    'Paste text values only, without formulas.',
    'ໃສ່ເປັນຂໍ້ຄວາມ ບໍ່ໃຊ້ສູດ.',
  ],
  READ_ONLY: [
    '기존 ID와 현재 정보는 그대로 두고 E~G열만 수정하세요.',
    'Keep the original ID and details. Only edit E–G.',
    'ຮັກສາ ID ແລະ ຂໍ້ມູນເດີມ. ແກ້ໄຂສະເພາະ E–G.',
  ],
  PHONE: [
    '연락처는 앞자리 0이 보존되도록 텍스트로 입력하세요. 여러 번호는 / 로 구분하세요.',
    'Enter phone numbers as text to keep leading zeros. Separate numbers with /.',
    'ໃສ່ເບີໂທເປັນຂໍ້ຄວາມເພື່ອຮັກສາເລກ 0 ທາງໜ້າ. ແຍກດ້ວຍ /.',
  ],
  DUP_ID: [
    '엑셀에 동일한 고객 ID 행이 여러 개 있습니다.',
    'Duplicate customer ID row in the file.',
    'ມີແຖວ ID ລູກຄ້າຊ້ຳໃນໄຟລ໌.',
  ],
  TARGET: [
    '통합할 두 행과 대표 ID를 확인하세요. 같은 G열 값은 대표 행과 통합할 행에 함께 입력할 수 있습니다.',
    'Missing or self target. Keep the destination row in this file.',
    'ລະບຸ ID ຫຼັກອື່ນທີ່ມີໃນໄຟລ໌.',
  ],
  INVALID_CUSTOMER_ID: [
    '이름과 연락처는 각각 160자 이내로 입력하세요.',
    'Name and phone are limited to 160 characters each.',
    'ຊື່ ແລະ ເບີໂທບໍ່ເກີນ 160 ຕົວອັກສອນ.',
  ],
  RESERVED_CUSTOMER_ID: [
    'LK 0001·0002는 통합할 수 없습니다.',
    'LK 0001 and 0002 cannot be merged.',
    'ຫ້າມລວມ LK 0001 ແລະ 0002.',
  ],
  UNKNOWN_CUSTOMER_NAME: [
    '이름은 실제 이름으로 수정하세요. 불명 이력 통합 시에는 E·F열을 비우고 G열에서 대표 ID를 선택하세요.',
    'An unidentified recipient cannot be registered.',
    'ບໍ່ສາມາດລົງທະບຽນຜູ້ຮັບບໍ່ຮູ້ຊື່.',
  ],
  DUPLICATE_RECORD: [
    '다른 고객의 기존 이름·번호 조합과 겹칩니다. 해당 고객과 통합할지 검토하세요.',
    'Name and phone already belong to another ID. Review the match.',
    'ຊື່ ແລະ ເບີໂທກົງກັບ ID ອື່ນ. ກວດຄືນ.',
  ],
  SEPARATE_CUSTOMER_IDS: [
    '지불처를 분리해야 하는 고객입니다. 통합하거나 교차 수정할 수 없습니다.',
    'Separate payer records must stay separate.',
    'ຕ້ອງແຍກລູກຄ້າທີ່ມີຜູ້ຈ່າຍຕ່າງກັນ.',
  ],
  LOWEST_CUSTOMER_ID_REQUIRED: [
    '번호가 작은 고객 ID를 대표로 입력하세요.',
    'Keep the lowest customer number.',
    'ເລືອກ ID ທີ່ມີເລກນ້ອຍສຸດ.',
  ],
  COMBINED_CONTACT_TOO_LONG: [
    '통합 후 이름 또는 연락처가 160자를 넘습니다.',
    'Combined name or phone exceeds 160 characters.',
    'ຊື່ ຫຼື ເບີໂທຫຼັງລວມເກີນ 160 ຕົວອັກສອນ.',
  ],
  RECORD_CHANGED: [
    '고객 또는 연결 이력이 변경됐습니다. 새로 내려받아 다시 확인하세요.',
    'Customer or links changed. Download again and review.',
    'ຂໍ້ມູນປ່ຽນແລ້ວ. ດາວໂຫຼດໃໝ່ ແລະ ກວດຄືນ.',
  ],
  BULK_SELECTION_INVALID: [
    '같은 ID의 수정과 통합, 연쇄 통합은 분리하세요. 한 그룹은 100개, 한 파일은 대표 포함 1,000개까지 적용됩니다.',
    'Separate edits and chained merges. Up to 100 IDs per group, 1,000 affected IDs including targets.',
    'ແຍກການແກ້ໄຂ ແລະ ລວມ ID. ສູງສຸດ 100 ID ຕໍ່ກຸ່ມ, 1,000 ຕໍ່ຄັ້ງ.',
  ],
  REVIEW: [
    '변경 내역을 다시 확인하고 사유를 1~500자로 입력한 뒤 승인하세요.',
    'Review again and confirm with a reason of 1–500 characters.',
    'ກວດຄືນ ແລະ ຢືນຢັນພ້ອມເຫດຜົນ 1–500 ຕົວອັກສອນ.',
  ],
  FORBIDDEN: [
    '승인된 총괄 관리자만 사용할 수 있습니다.',
    'Only active, approved administrators may use this feature.',
    'ສະເພາະຜູ້ບໍລິຫານສູງສຸດທີ່ອະນຸມັດແລ້ວ.',
  ],
  SERVER: [
    '처리 결과를 확인할 수 없습니다. 고객 ID 내역을 새로 확인하세요.',
    'Result unavailable. Refresh the customer registry before retrying.',
    'ກວດຜົນບໍ່ໄດ້. ກວດຂໍ້ມູນລູກຄ້າອີກຄັ້ງ.',
  ],
};
export function message(key, lang) {
  return (Object.hasOwn(messages, key) ? messages[key] : messages.SERVER)[
    lang === 'en' ? 1 : lang === 'lo' ? 2 : 0
  ];
}

function parseCode(raw) {
  const m = String(raw).trim().match(/^(?:LK\s*)?(\d{1,9})$/i);
  return m ? Number(m[1]) : 0;
}
export function plan(lines, snapshot, lang) {
  const errors = [], pending = [], seen = new Map(), byNo = new Map(snapshot.map((c) => [c.customer_no, c]));
  const error = (key, r) =>
    errors.push({ row: r?.row || 0, code: r?.c ? code(r.c.customer_no) : '', message: message(key, lang) });
  for (const line of lines) {
    const [, id, name, phone, newName, newPhone, dest] = line.values;
    const c = byNo.get(parseCode(id));
    const r = { row: line.row, c };
    if (line.problem) {
      error(line.problem, r);
      continue;
    }
    if (!c || id !== code(c.customer_no)) {
      error('READ_ONLY', r);
      continue;
    }
    if (seen.has(c.customer_no)) {
      error('DUP_ID', r);
      continue;
    }
    if (name !== c.name || phone !== (c.phone || '')) {
      error(line.values[12] === c.version ? 'READ_ONLY' : 'RECORD_CHANGED', r);
      continue;
    }
    r.stale = line.values[12] !== c.version;
    r.name = newName.trim() || name;
    r.phone = newPhone.trim() || phone;
    r.edit = r.name !== name || r.phone !== phone;
    r.to = dest.trim() ? parseCode(dest) : null;
    seen.set(c.customer_no, r);
    if (!r.edit && r.to === null) continue;
    if (r.stale) {
      error('RECORD_CHANGED', r);
      continue;
    }
    if (r.name.length > 160 || r.phone.length > 160) {
      error('INVALID_CUSTOMER_ID', r);
      continue;
    }
    if (r.edit && marked(r.name)) {
      error('UNKNOWN_CUSTOMER_NAME', r);
      continue;
    }
    if (
      r.phone !== phone &&
      (line.numericPhone ||
        !r.phone.split(/[/,;\n\r]+/).every((x) =>
          /^\s*\+?[\d\s().-]+$/.test(x) && x.replace(/\D/g, '').length >= 5 &&
          x.replace(/\D/g, '').length <= 16
        ))
    ) {
      error('PHONE', r);
      continue;
    }
    pending.push(r);
  }
  // Filling G down over the entire group is equivalent to leaving the survivor blank.
  // Only collapse a self reference if another row actually points to that ID.
  const destinations = new Set(pending.filter(r => r.to !== null && r.to !== r.c.customer_no).map(r => r.to));
  for (const r of pending) {
    if (r.to === r.c.customer_no && destinations.has(r.to) && !r.edit) r.to = null;
  }
  const selected = new Set();
  const requested = pending.filter(r => r.edit || r.to !== null);
  for (const r of requested) {
    const target = r.to === null ? r : seen.get(r.to);
    if (!target || r.to === r.c.customer_no) {
      error('TARGET', r);
      continue;
    }
    if (r.to !== null) {
      if (target.stale) {
        error('RECORD_CHANGED', target);
        continue;
      }
      if (r.edit || target.edit || target.to !== null) {
        error('BULK_SELECTION_INVALID', r);
        continue;
      }
      if (r.to <= 2 || r.c.customer_no <= 2) {
        error('RESERVED_CUSTOMER_ID', r);
        continue;
      }
      if (r.to > r.c.customer_no) {
        error('LOWEST_CUSTOMER_ID_REQUIRED', r);
        continue;
      }
    }
    selected.add(r);
    selected.add(target);
  }
  if (selected.size > 1000) error('BULK_SELECTION_INVALID');
  const rows = errors.length ? [] : [...selected].map(({ c, name, phone, to }) => ({
    id: c.id,
    updated_at: c.updated_at,
    version: c.version,
    customer_no: c.customer_no,
    target_id: byNo.get(to ?? c.customer_no).id,
    name,
    phone,
  })).sort((a, b) => a.customer_no - b.customer_no);
  function summarize(finalRows) {
    const after = new Map(finalRows.map((c) => [c.customer_no, c]));
    return requested.map(({ row, c, to }) => {
      const dst = byNo.get(to), final = after.get(to ?? c.customer_no);
      if (!final) throw Error('SERVER');
      return {
        row,
        code: code(c.customer_no),
        action: dst ? 'merge' : 'edit',
        name: c.name,
        phone: c.phone || '',
        new_name: final.name,
        new_phone: final.phone || '',
        target: dst ? code(to) : '',
        target_name: dst?.name || '',
        target_phone: dst?.phone || '',
        shipments: c.shipments,
        members: c.members,
        ...(dst && final.recovered?.length ? { recovered: final.recovered } : {}),
      };
    });
  }
  return { rows, errors, summarize, dbError: (key, no) => error(key, seen.get(no)) };
}
