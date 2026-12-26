import { strFromU8, unzipSync } from 'npm:fflate@0.8.2';
import { SaxesParser } from 'npm:saxes@6.0.0';
import { headers } from './workbook.mjs';

export const MAX_BYTES = 5 * 1024 * 1024;
function check(ok, reason = 'BAD_FILE') {
  if (!ok) throw Error(reason);
}
function parse(data, start, end = () => {}, text = () => {}) {
  check(data);
  const body = strFromU8(data);
  check(!/<!DOCTYPE|<!ENTITY/i.test(body));
  const reader = new SaxesParser();
  const local = (name) => name.split(':').pop();
  reader.on('opentag', (t) => start(local(t.name), t.attributes));
  reader.on('closetag', (t) => end(local(t.name)));
  reader.on('text', text);
  reader.on('cdata', text);
  reader.write(body).close();
}
const decode = (v) => v.replace(/_x([0-9a-f]{4})_/gi, (_, num) => String.fromCharCode(parseInt(num, 16)));

// Read the named sheet only, including files resaved by Excel with shared strings,
// sparse rows and different sheet numbers. Never evaluate formulas or fetch links.
function read(bytes) {
  check(bytes.length <= MAX_BYTES, 'TOO_BIG');
  const meta = new Set(['xl/workbook.xml', 'xl/_rels/workbook.xml.rels']);
  let size = 0, entries = 0;
  const names = new Set();
  const files = unzipSync(bytes, {
    filter: (f) => {
      check(
        ++entries <= 256 && !names.has(f.name) && !f.name.includes('..') && !/vbaProject\.bin$/i.test(f.name),
      );
      names.add(f.name);
      size += f.originalSize;
      check(size <= 48 * 1024 * 1024, 'TOO_BIG');
      return meta.has(f.name);
    },
  });
  let id = '', sheet = '';
  parse(files['xl/workbook.xml'], (tag, a) => {
    if (tag === 'sheet' && a.name === '고객 ID') {
      check(!id && a['r:id'] && (!a.state || a.state === 'visible'));
      id = a['r:id'];
    }
  });
  check(id);
  parse(files['xl/_rels/workbook.xml.rels'], (tag, a) => {
    if (tag === 'Relationship' && a.Id === id) {
      check(!sheet && !a.TargetMode && a.Type?.endsWith('/worksheet'));
      sheet = a.Target.startsWith('/') ? a.Target.slice(1) : 'xl/' + a.Target;
      check(/^xl\/worksheets\/sheet\d+\.xml$/.test(sheet));
    }
  });
  check(sheet && names.has(sheet));
  const shared = 'xl/sharedStrings.xml';
  const parts = unzipSync(bytes, {
    filter: (f) => {
      if (f.name !== sheet && f.name !== shared) return false;
      check(f.originalSize <= 10 * 1024 * 1024, 'TOO_BIG');
      return true;
    },
  });
  const strings = [];
  if (parts[shared]) {
    let s = '', t = false, phonetic = false;
    parse(parts[shared], (tag) => {
      if (tag === 'si') s = '';
      if (tag === 'rPh') phonetic = true;
      if (tag === 't' && !phonetic) t = true;
    }, (tag) => {
      if (tag === 't') t = false;
      if (tag === 'rPh') phonetic = false;
      if (tag === 'si') {
        check(strings.length < 120000, 'TOO_BIG');
        strings.push(decode(s));
      }
    }, (v) => {
      if (t) s += v;
    });
  }
  const lines = [];
  let line = null, k = -1, type = '', value = '', reading = false, phonetic = false, previous = 0;
  parse(parts[sheet], (tag, a) => {
    if (tag === 'row') {
      const row = Number(a.r);
      check(!line && Number.isInteger(row) && row > previous && row <= 20001, 'BAD_FILE');
      previous = row;
      line = { row, values: Array(headers.length).fill(''), numericPhone: false };
    }
    if (tag === 'c') {
      check(line && k === -1);
      const match = /^([A-Z])(\d+)$/.exec(a.r || '');
      check(match && Number(match[2]) === line.row);
      k = match[1].charCodeAt(0) - 65;
      check(k < headers.length && !line.values[k]);
      type = a.t || 'n';
      value = '';
    }
    if (tag === 'f' && line) line.problem = 'FORMULA';
    if (tag === 'rPh') phonetic = true;
    if (k >= 0 && (tag === 'v' || (tag === 't' && !phonetic))) reading = true;
  }, (tag) => {
    if (tag === 'v' || tag === 't') reading = false;
    if (tag === 'rPh') phonetic = false;
    if (tag === 'c') {
      check(k >= 0 && line);
      if (type === 's' && value !== '') {
        check(/^\d+$/.test(value) && Number(value) < strings.length);
        value = strings[Number(value)];
      } else if (type === 'inlineStr' || type === 'str') value = decode(value);
      else if (value !== '' && type !== 'n') line.problem = 'BAD_FILE';
      if (k === 5 && type === 'n' && value !== '') line.numericPhone = true;
      check(value.length <= (k === 8 ? 32767 : 2048), 'TOO_BIG');
      line.values[k] = value;
      k = -1;
    }
    if (tag === 'row') {
      check(k === -1 && line);
      if (line.problem || line.values.some(Boolean)) lines.push(line);
      line = null;
    }
  }, (v) => {
    if (reading) value += v;
  });
  const first = lines.shift();
  check(first?.row === 1 && !first.problem && headers.every((v, i) => v === first.values[i]) && lines.length);
  return lines;
}
export function readWorkbook(bytes) {
  try {
    return read(bytes);
  } catch (e) {
    throw Error(e.message === 'TOO_BIG' ? 'TOO_BIG' : 'BAD_FILE');
  }
}
