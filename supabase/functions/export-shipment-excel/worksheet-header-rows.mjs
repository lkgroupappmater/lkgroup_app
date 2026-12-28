// Approved workbook fonts only use the first few rows in certain sheets.
// Fall back before invoking transform if the canonical contiguous prefix is absent.
const encoder = new TextEncoder();
const limit = 256 * 1024;
export function rewriteWorksheetHeaderRows(source, last, transform) {
  if (!(source instanceof Uint8Array) || !source.length || last < 1) return null;
  if (source[0] === 0xef && source[1] === 0xbb && source[2] === 0xbf) return null;
  for (let size = Math.min(32768, source.length);;) {
    const prefix = new TextDecoder().decode(source.subarray(0,size), {stream:size<source.length});
    const openings = /<row\b[^>]*\br="(\d+)"[^>]*>/g;
    const rows = [];
    let end = 0;
    while (rows.length < last) {
      const start = openings.exec(prefix);
      if (!start) break;
      if (Number(start[1]) !== rows.length + 1 || start[0].endsWith('/>')) return null;
      const close = prefix.indexOf('</row>',openings.lastIndex);
      if (close < 0) break;
      end = close + 6;
      rows.push({start:start.index, end, number:start[1]});
      openings.lastIndex = end;
    }
    if (rows.length === last) {
      let head = '', cursor = 0, changed = false;
      for (const row of rows) {
        const before = prefix.slice(row.start,row.end);
        const after = transform(before,row.number);
        changed ||= before !== after;
        head += prefix.slice(cursor,row.start) + after;
        cursor = row.end;
      }
      if (!changed) return source;
      const oldLength = encoder.encode(prefix.slice(0,end)).length;
      const newHead = encoder.encode(head);
      const result = new Uint8Array(newHead.length + source.length - oldLength);
      result.set(newHead);
      result.set(source.subarray(oldLength),newHead.length);
      return result;
    }
    if (size === source.length || size >= limit) return null;
    size = Math.min(size * 2, source.length, limit);
  }
}
