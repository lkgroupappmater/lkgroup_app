import { strToU8, zipSync } from 'npm:fflate@0.8.2';
import { candidates, code } from './review.mjs';

const xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const ss = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const office = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const packageRelationships = 'http://schemas.openxmlformats.org/package/2006/relationships';
const packageContentTypes = 'http://schemas.openxmlformats.org/package/2006/content-types';
const contentType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.';
export const headers = [
  '검토 그룹',
  '고객 ID',
  '현재 이름',
  '현재 연락처',
  '수정 이름',
  '수정 연락처',
  '통합할 대표 ID',
  'Remark',
  '관련 고객 ID',
  '화물',
  '회원',
  '불일치',
  'LK_REGISTRY_V1',
];
const esc = (v) =>
  String(v ?? '').replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g, '')
    .replace(/_x[0-9a-f]{4}_/gi, (m) => '_x005F_' + m.slice(1)).replaceAll('&', '&amp;').replaceAll(
      '<',
      '&lt;',
    )
    .replaceAll('>', '&gt;').replaceAll('\r', '&#13;');
const col = (i) => String.fromCharCode(65 + i);
const fill = [
  'none',
  'gray125',
  '172752',
  '13796D',
  '935016',
  'F2F6FB',
  'E3F6F2',
  'FFF1D9',
  'FFF4CE',
  'FDE4DE',
  'E8F1FC',
  'FFFFFF',
];
const styles = xml + '<styleSheet xmlns="' + ss + '"><fonts count="4">' +
  [['253755', false], ['FFFFFF', true], ['164383', true], ['9D3428', true]].map(([c, b]) =>
    '<font>' + (b ? '<b/>' : '') + '<sz val="10"/><color rgb="FF' + c +
    '"/><name val="Malgun Gothic"/></font>'
  ).join('') +
  '</fonts><fills count="' + fill.length + '">' +
  fill.map((c, i) =>
    '<fill><patternFill patternType="' + (i < 2 ? c : 'solid') + '">' +
    (i < 2 ? '' : '<fgColor rgb="FF' + c + '"/><bgColor indexed="64"/>') + '</patternFill></fill>'
  ).join('') +
  '</fills><borders count="2"><border/><border><left/><right style="thin"><color rgb="FFE0E7F1"/></right><top/><bottom style="thin"><color rgb="FFE0E7F1"/></bottom><diagonal/></border></borders>' +
  '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>' +
  '<cellXfs count="12">' +
  [[0, 0], [1, 2], [1, 3], [1, 4], [0, 11], [0, 5], [2, 6], [3, 7], [0, 8], [3, 9], [2, 10], [2, 11]].map((
    [f, b],
    i,
  ) =>
    '<xf numFmtId="' + (i ? 49 : 0) + '" fontId="' + f + '" fillId="' + b + '" borderId="' + (i ? 1 : 0) +
    '" xfId="0" applyNumberFormat="1" applyAlignment="1" applyFont="1" applyFill="1" applyBorder="1"><alignment vertical="center" horizontal="' +
    (i < 4 ? 'center' : 'left') + '" wrapText="1" indent="' + (i < 4 ? 0 : 1) + '"/></xf>'
  ).join('') +
  '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>';

function sheet(name, widths, header, body, frozen = 1) {
  const main = name === '고객 ID', end = col(widths.length - 1) + (body.length + 1);
  const rows = [header, ...body].map((values, i) => {
    const priority = main && values[0] !== '' && i > 0;
    const height = !i ? 30 : name === '사용 안내' ? 53 : main ? 42 : 31;
    const cells = values.map((value, k) => {
      const input = main && k >= 4 && k <= 6;
      let s = i % 2 ? 4 : 5;
      if (i === 0) s = input ? (k === 6 ? 3 : 2) : 1;
      else if (input) s = k === 6 ? 7 : 6;
      else if (main && k === 7 && value) s = String(value).includes('지불처') ? 9 : 8;
      else if (main && k === 0 && priority) s = 10;
      else if ((main && k === 1) || (!main && !k)) s = 11;
      // All user-provided fields are literal strings. Numeric-looking phones keep their leading zero.
      const begin = '<c r="' + col(k) + (i + 1) + '" s="' + s + '"';
      if (value === '' || value == null) return begin + '/>';
      const v = String(value);
      if (v.length > 32767) throw Error('TOO_BIG');
      return begin + ' t="inlineStr"><is><t xml:space="preserve">' + esc(v) + '</t></is></c>';
    }).join('');
    return '<row r="' + (i + 1) + '" ht="' + height + '" customHeight="1">' + cells + '</row>';
  }).join('');
  const top = col(frozen) + '2';
  return xml + '<worksheet xmlns="' + ss + '"><sheetPr><tabColor rgb="FF' +
    (main ? '13796D' : name === '사용 안내' ? 'D99139' : '5578A8') + '"/></sheetPr>' +
    '<dimension ref="A1:' + end +
    '"/><sheetViews><sheetView workbookViewId="0" showGridLines="0" zoomScale="90"><pane xSplit="' + frozen +
    '" ySplit="1" topLeftCell="' + top + '" activePane="bottomRight" state="frozen"/>' +
    '<selection pane="topRight" activeCell="' + col(frozen) + '1" sqref="' + col(frozen) +
    '1"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/><selection pane="bottomRight" activeCell="' +
    top + '" sqref="' + top + '"/></sheetView></sheetViews>' +
    '<sheetFormatPr defaultRowHeight="24"/><cols>' +
    widths.map((w, i) =>
      '<col min="' + (i + 1) + '" max="' + (i + 1) + '" width="' + (w || 14) + '" customWidth="1"' +
      (!w ? ' hidden="1"' : '') + '/>'
    ).join('') + '</cols><sheetData>' + rows + '</sheetData>' +
    (name !== '사용 안내' ? '<autoFilter ref="A1:' + end + '"/>' : '') +
    (main
      ? '<dataValidations count="2"><dataValidation type="textLength" operator="lessThanOrEqual" allowBlank="1" showErrorMessage="1" errorTitle="160자 제한" error="160자 이내로 입력해 주세요." sqref="E2:F' +
        (body.length + 1) + '"><formula1>160</formula1></dataValidation>' +
        '<dataValidation type="list" allowBlank="1" showErrorMessage="1" error="같은 시트에 있는 더 작은 대표 ID를 선택하세요." sqref="G2:G' +
        (body.length + 1) + '"><formula1>$B$2:$B$' + (body.length + 1) +
        '</formula1></dataValidation></dataValidations>'
      : '') +
    '</worksheet>';
}

function timestamp(value) {
  if (!value) return '';
  return new Date(Date.parse(value) + 7 * 3600e3).toISOString().slice(0, 19).replace('T', ' ');
}
export function workbook(snapshot, now = new Date()) {
  const sorted = candidates(snapshot.rows);
  const count = sorted.length, flagged = sorted.filter((r) => r.related).length;
  if (!count) throw Error('SERVER');
  const instructions = [
    [
      '내려받은 시각',
      timestamp(now) + '  라오스 시간  |  고객 ID ' + count + '개  |  중복 검토 대상 ' + flagged + '개',
    ],
    [
      '1   검토 그룹',
      '고객 ID 시트의 Remark와 관련 고객 ID를 확인하세요. 같은 이름과 번호, 비슷한 표기는 검토 단서입니다. 지불처와 회원이 다른 경우 각각 유지하세요.',
    ],
    [
      '2   이름·번호 수정',
      '초록색 E·F열에는 변경할 항목만 입력하세요. 빈칸은 원래 값을 유지합니다. 연락처는 텍스트로 입력하고 앞자리 0을 확인하세요. 기존 번호도 유지하려면 두 번호를 / 로 구분해 함께 적으세요.',
    ],
    [
      '3   통합',
      '통합할 행의 G열에서 그룹의 가장 작은 고객 ID를 선택하세요. 대표 행은 비워 두거나 같은 ID를 넣어도 됩니다. 예를 들어 두 행 모두 LK 0031을 선택해도 됩니다.',
    ],
    [
      '수취인 불명 이력',
      '일반과 불명 이력 모두 G열에서 통합합니다. 예를 들어 LK 0031은 일반 0031, 불명 이력 9031로 구분합니다. ID 도입 전 항차의 기존 명세서 번호는 유지합니다. 과거 영수 번호와 화물 원문은 연결 이력에서 확인하세요.',
    ],
    [
      '통합 전 확인',
      '여러 ID의 이름과 연락처를 합치고 화물·회원 연결을 옮깁니다. 같은 ID의 수정과 통합은 따로 진행하세요. LK 0001과 LK 0002는 통합할 수 없습니다.',
    ],
    [
      '4   업로드와 승인',
      '이 파일을 .xlsx로 저장하고 고객 ID 관리에 업로드하세요. 변경 전후와 이동 건수를 확인하고 사유를 입력해 승인해야 반영됩니다. 오류가 있으면 전체가 보류됩니다.',
    ],
    [
      '정렬·필터',
      '맨 위의 필터로 전체 행을 함께 정렬하세요. 숨겨진 버전 열을 유지하고 수식은 값으로 붙여 넣으세요. 필터로 숨긴 행의 입력값도 검토 대상입니다. 행 삭제는 고객 삭제로 반영되지 않습니다.',
    ],
    [
      '적용 범위',
      '대표 포함 최대 1,000개 ID, 한 그룹은 100개까지입니다. 연락처 변경은 고객 ID 원장에 적용되며 과거 화물과 회원의 원본 정보는 유지됩니다. 변경·연결 이력 시트는 조회용입니다.',
    ],
    [
      '개인정보 보호',
      '고객 연락처가 포함된 파일입니다. 담당자만 사용하고 작업이 끝나면 안전하게 보관하거나 삭제하세요.',
    ],
    [
      'English',
      'Edit only E (new name), F (new phone, / for multiple) or G (lowest ID on retiring rows or all rows). Recovered shipments keep a 9 prefix. Review links and payers before confirming.',
    ],
    ['ລາວ', 'ແກ້ໄຂ E ຊື່ໃໝ່ ຫຼື F ເບີໃໝ່ (ແຍກດ້ວຍ /). ໃສ່ ID ຫຼັກທີ່ນ້ອຍກວ່າໃນ G ຂອງທຸກແຖວທີ່ຕ້ອງການລວມ. ກວດຄືນຜູ້ຈ່າຍກ່ອນຢືນຢັນ.'],
  ];
  const sheets = [
    [
      '고객 ID',
      [15, 15, 25, 26, 24, 27, 20, 38, 30, 10, 10, 11, 0],
      headers,
      sorted.map(
        (r) => [
          r.group ? 'G' + String(r.group).padStart(4, '0') : '',
          code(r.customer_no),
          r.name,
          r.phone || '',
          '',
          '',
          '',
          r.remark,
          r.related,
          r.shipments,
          r.members,
          r.mismatches,
          r.version,
        ],
      ),
      2,
    ],
    ['사용 안내', [26, 108], ['LK GROUP', '고객 ID 일괄 수정 및 통합'], instructions],
    [
      '변경 이력',
      [16, 24, 26, 26, 26, 26, 18, 48],
      [
        '고객 ID',
        '변경 시각 (라오스)',
        '변경 전 이름',
        '변경 전 연락처',
        '변경 후 이름',
        '변경 후 연락처',
        '통합된 대표 ID',
        '사유',
      ],
      snapshot.history.map(
        (h) => [
          code(h.customer_no),
          timestamp(h.at),
          h.before_name,
          h.before_phone,
          h.after_name,
          h.after_phone,
          h.merged_number ? code(h.merged_number) : '',
          h.reason,
        ],
      ),
    ],
    [
      '연결 이력',
      [16, 15, 50, 30, 30, 14, 19, 21],
      ['현재 고객 ID', '구분', '연결 내역', '등록 이름', '등록 연락처', '불일치', '항차 고객 코드', '수취인 이력'],
      snapshot.sources.map(
        (s) => [
          code(s.customer_no),
          s.kind === 'shipment' ? '화물' : s.kind === 'profile' ? '회원' : s.kind,
          s.label,
          s.name,
          s.phone,
          s.mismatch ? '확인 필요' : '',
          s.kind === 'shipment' ? s.cargo_code || '' : '',
          s.was_unknown ? '수취인 불명 이력' : '',
        ],
      ),
    ],
  ];
  const files = {};
  const part = (path, body) => {
    files[path] = strToU8(body);
  };
  const relationships = (entries) =>
    xml + '<Relationships xmlns="' + packageRelationships + '">' + entries.map(([type, target], i) =>
      '<Relationship Id="rId' + (i + 1) + '" Type="' + office + '/' + type + '" Target="' + target + '"/>'
    ).join('') + '</Relationships>';
  const sheetPath = (i) => 'worksheets/sheet' + (i + 1) + '.xml';
  const overrides = [
    ['workbook.xml', 'sheet.main'],
    ['styles.xml', 'styles'],
    ...sheets.map((_, i) => [sheetPath(i), 'worksheet']),
  ];
  part(
    '[Content_Types].xml',
    xml + '<Types xmlns="' + packageContentTypes +
      '"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>' +
      overrides.map(([path, type]) =>
        '<Override PartName="/xl/' + path + '" ContentType="' + contentType + type + '+xml"/>'
      ).join('') + '</Types>',
  );
  part('_rels/.rels', relationships([['officeDocument', 'xl/workbook.xml']]));
  part(
    'xl/_rels/workbook.xml.rels',
    relationships([...sheets.map((_, i) => ['worksheet', sheetPath(i)]), ['styles', 'styles.xml']]),
  );
  part(
    'xl/workbook.xml',
    xml + '<workbook xmlns="' + ss + '" xmlns:r="' + office +
      '"><bookViews><workbookView activeTab="0"/></bookViews><sheets>' +
      sheets.map(([name], i) =>
        '<sheet name="' + name + '" sheetId="' + (i + 1) + '" r:id="rId' + (i + 1) + '"/>'
      ).join('') + '</sheets></workbook>',
  );
  part('xl/styles.xml', styles);
  sheets.forEach((args, i) => part('xl/' + sheetPath(i), sheet(...args)));
  return { bytes: zipSync(files, { level: 3 }), count, candidates: flagged };
}
