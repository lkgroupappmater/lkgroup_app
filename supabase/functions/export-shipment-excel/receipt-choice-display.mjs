// The VBA reader represents each original CP949 byte as a Latin-1 character.
// Keep all existing localized code and compare both old and new saved choices.
const legacyPrefix = '[\xb0\xed\xb0\xb4 ';  // [고객
const displayPrefix = '[ID \xb9\xf8\xc8\xa3 ';  // [ID 번호
const displayMarker = "' LK_RECEIPT_CHOICE_DISPLAY_V1";
const legacyTest = 'Left$(selected, 4) = "' + legacyPrefix + '"';

export function updateChoiceSource(source) {
  if (source.includes(displayMarker + '\r\n')) return {source, installed:true};
  const changes = [
    ['answer.Add Array(pos, mode, "' + legacyPrefix + '" & ident',
     'answer.Add Array(pos, mode, "' + displayPrefix + '" & ident'],
    ['If Left$(selected, 4) <> "' + legacyPrefix + '" Then Exit Function',
     displayMarker + '\r\n    If Left$(selected, 7) <> "' + displayPrefix + '" And Not (' + legacyTest + ') Then Exit Function'],
    ['If Not ok Then Exit Function\r\n    If Left$(CStr(host.Cells(r, 1).Value2)',
     'If Not ok Then Exit Function\r\n    If ' + legacyTest + ' Then selected = "' + displayPrefix + '" & Mid$(selected, 5)\r\n    If Left$(CStr(host.Cells(r, 1).Value2)'],
  ];
  // Match each complete anchor exactly once before making any changes.
  if (!changes.every(([before]) => source.includes(before) && source.indexOf(before) === source.lastIndexOf(before))) {
    return {source, installed:false};
  }
  for (const [before, after] of changes) source = source.replace(before, () => after);
  return {source, installed:true};
}

export const CHOICE_COLUMN_WIDTH = 76;
const widthTag = (min, max) => '<col min="' + min + '" max="' + max + '" width="' + CHOICE_COLUMN_WIDTH + '" customWidth="1"/>';
function attribute(tag, key, value) {
  const pattern = new RegExp(' ' + key + '="[^"]*"');
  if (pattern.test(tag)) return tag.replace(pattern, ' ' + key + '="' + value + '"');
  return tag.replace('/>', ' ' + key + '="' + value + '"/>');
}

// A native Excel validation dropdown takes its width from the receiving cell.
// Change only E/F definitions, preserving adjacent columns and all row/cell XML.
export function widenReceiptChoices(xml) {
  const section = /<cols>([\s\S]*?)<\/cols>/;
  if (!section.test(xml)) {
    return xml.replace(/<sheetData\b/, '<cols>' + widthTag(5, 6) + '</cols><sheetData');
  }
  return xml.replace(section, (_, columns) => {
    let next = 5;
    let output = columns.replace(/<col\b[^>]*\/>/g, tag => {
      const min = Number(/\bmin="(\d+)"/.exec(tag)?.[1]);
      const max = Number(/\bmax="(\d+)"/.exec(tag)?.[1]);
      if (!min || !max || min > max) throw Error('Invalid receipt column range');
      let before = '';
      if (next <= 6 && min > next) {
        const last = Math.min(6, min - 1);
        before = widthTag(next, last);
        next = last + 1;
      }
      if (max < 5 || min > 6) return before + tag;
      const first = Math.max(min, 5), last = Math.min(max, 6);
      next = last + 1;
      if (Number(/\bwidth="([^"]+)"/.exec(tag)?.[1]) >= CHOICE_COLUMN_WIDTH) return before + tag;
      if (min < first) before += attribute(tag, 'max', first - 1);
      let middle = attribute(attribute(tag, 'min', first), 'max', last);
      middle = attribute(attribute(middle, 'width', CHOICE_COLUMN_WIDTH), 'customWidth', 1);
      const after = max > last ? attribute(tag, 'min', last + 1) : '';
      return before + middle + after;
    });
    if (next <= 6) output += widthTag(next, 6);
    return '<cols>' + output + '</cols>';
  });
}
