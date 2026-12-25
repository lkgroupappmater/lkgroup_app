import { isLaoPostTracking, laoPostCaptionNumbers } from './lao-post.mjs';
import { jtOrMixayCarrier } from './receipt-barcode.mjs';

export const MAX_FILES = 50;
export const MAX_FILE_BYTES = 5 * 1024 * 1024;
export const MAX_TOTAL_BYTES = 250 * 1024 * 1024;
export const CARRIER_CODES = ['HAL', 'ANS', 'MIXAY', 'JT', 'LAOPOST'];
export function validateFiles(files) {
  if (!Array.isArray(files) || !files.length || files.length > MAX_FILES) throw Error('INVALID_BATCH');
  let total = 0;
  return files.map(f => {
    if (!f || !Number.isSafeInteger(f.size) || f.size < 13 || f.size > MAX_FILE_BYTES) throw Error('FILE_TOO_LARGE');
    total += f.size;
    if (total > MAX_TOTAL_BYTES) throw Error('FILE_TOO_LARGE');
    const ext = String(f.name ?? '').split('.').pop().toLowerCase();
    if (!['jpg', 'jpeg', 'png', 'webp'].includes(ext)) throw Error('INVALID_IMAGE');
    return {name: String(f.name).slice(0, 180), size: f.size, ext: ext === 'jpeg' ? 'jpg' : ext};
  });
}
export function imageMime(bytes) {
  if (!bytes || bytes.length < 13 || bytes.length > MAX_FILE_BYTES) throw Error('INVALID_IMAGE');
  if (bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) return 'image/jpeg';
  if ([137,80,78,71,13,10,26,10].every((v,i) => bytes[i] === v)) return 'image/png';
  if (String.fromCharCode(...bytes.slice(0,4)) === 'RIFF' && String.fromCharCode(...bytes.slice(8,12)) === 'WEBP') return 'image/webp';
  throw Error('INVALID_IMAGE');
}
function captionNumber(carrier, text) {
  // Keep token boundaries so a phone, branch ID, partial number or longer
  // identifier cannot turn into a waybill through a substring match.
  const compact = text.toUpperCase().replace(/[ \t\u00a0]+/g, ' ').trim();
  let matches;
  if (carrier === 'ANS') {
    const right = /[|｜]\s*((?:\d[ \t]*){13})(?![ \t]*\d|[A-Z])/.exec(compact);
    if (right) return right[1].replace(/\s/g,'');
    matches = compact.match(/(?:^|[^A-Z0-9])((?:\d[ \t]*){13})(?![ \t]*\d|[A-Z])/g);
  } else if (carrier === 'HAL') {
    matches = compact.match(/(?:^|[^A-Z0-9])V[ \t]*T[ \t]*E[ \t-]*(?:\d[ \t]*){11}(?![ \t]*\d|[A-Z])/g);
  }
  const numbers = [...new Set((matches || []).map(x => x.replace(/[^A-Z0-9]/g,'')))];
  return numbers.length === 1 ? numbers[0] : '';
}

function printedCarriers(text) {
  const brand = text.toUpperCase();
  return [
    ['ANS', /\bANOU\s*SITH(?:\s*EXPRESS)?\b|\bAN[ZS]\b|ອານຸສິດ/],
    ['LAOPOST', /\bLAO\s*POST\b|\bPOST[\s-]*X\b|ໄປສະນີ\s*ລາວ/],
    ['HAL', /\bHOUNG\s*ALOUN\b|\bHAL(?:\s*EXPRESS)?\b|ຮຸ່ງອາລຸນ/],
    ['MIXAY', /\bMIXAY\b/],
    ['JT', /\bJ\s*&\s*T\b|\bJ\s*AND\s*T\b/],
  ].filter(([, pattern]) => pattern.test(brand)).map(([code]) => code);
}

function canReadLaoPost(draft) {
  return (!draft.carrier || draft.carrier === 'LAOPOST') && printedCarriers(draft.carrier_text || '').length <= 1;
}

function unusablePostalCaption(draft) {
  const number = draft.tracking_number;
  if (isLaoPostTracking(number)) return true; // A valid number needs matching caption evidence on this label.
  if (!canReadLaoPost(draft)) return false;
  if (/^[A-Z]{1,3}[0-9OILSBZ]{6,11}LA$/.test(number)) return true;
  if (!draft.carrier && /\bEMS\b/i.test(draft.carrier_text || '')) return true;
  if (draft.carrier !== 'LAOPOST') return false;
  return !/^[A-Z0-9][A-Z0-9-]{5,39}$/.test(number) ||
    /^\d{1,7}$|^\d{4}-\d\d-\d\d$|^\d{1,2}-\d{1,2}-\d{4}$|^\d+(?:LAK|KIP|KG)$/.test(number);
}

function postalConflict(draft) {
  draft.tracking_number = '';
  draft.barcode_conflict = true;
  draft.note = 'More than one postal tracking number is visible or the barcode and caption disagree. Check the number below the barcode.';
}

// Only use these two narrow formats with a checksum-verified barcode. An
// arbitrary 13-digit identifier or a model's carrier guess is not evidence.
function barcodeCarrier(value) {
  if (/^VTE\d{11}$/.test(value)) return 'HAL';
  if (/^826\d{10}$/.test(value)) return 'ANS';
  return '';
}

function applyDecodedNumbers(drafts, decoded) {
  // Associate a physical barcode only with an exact transcription in a group
  // photo. For an incomplete single label, require one compatible payload.
  if (!drafts.length) {
    for (const value of decoded.filter(n => /^(?:\d{13}|VTE\d{11})$/.test(n) || isLaoPostTracking(n) || jtOrMixayCarrier(n))) {
      drafts.push({carrier:isLaoPostTracking(value) ? 'LAOPOST' : barcodeCarrier(value) || jtOrMixayCarrier(value), tracking_number:value, decoded_barcode:value, receiver_name:'', receiver_phone:'',
        note:'Barcode read. Check the courier and recipient on the original receipt before saving.'});
    }
    return;
  }
  const regional = decoded.filter(jtOrMixayCarrier);
  const postal = decoded.filter(isLaoPostTracking);
  for (const d of drafts) {
    if (d.barcode_conflict) continue;
    if (regional.length) {
      // Never lend one label's barcode to a different recipient in a group.
      // Preserve the printed Mixay hyphens when the barcode omits them.
      const caption = (d.tracking_text || '').toUpperCase().replace(/\s/g, '');
      const printed = d.tracking_number || caption;
      const key = n => n.replace(/-/g, '');
      const match = regional.find(n => key(n) === key(printed)) ||
        (drafts.length === 1 && decoded.length === 1 ? regional[0] : '');
      if (match) {
        const code = jtOrMixayCarrier(match);
        const brands = printedCarriers(d.carrier_text || '');
        if ((d.carrier && d.carrier !== code) || brands.some(c => c !== code) ||
            /\bEMS\b/i.test(d.carrier_text || '') || (printed && key(printed) !== key(match))) {
          d.barcode_conflict = true;
          d.tracking_number = '';
          d.note = 'Barcode and printed label disagree. Check the original photo.';
          continue;
        }
        d.carrier = code;
        d.tracking_number = jtOrMixayCarrier(printed) === code ? printed : match;
        d.decoded_barcode = match;
        d.note = d.note.replace(/^Carrier logo\/name is unclear\. Select the carrier after checking the photo\.\s*/, '') ||
          'Tracking number read from the barcode. Check the other fields against the photo.';
        continue;
      }
    }
    if (!d.carrier && !printedCarriers(d.carrier_text || '').length && !/\bEMS\b/i.test(d.carrier_text || '') &&
        !laoPostCaptionNumbers(d.tracking_text || '').length) {
      // Preserve the recipient association on a group photo. A lone barcode
      // may fill an empty draft only when it is the sole label in the photo.
      const exact = decoded.filter(n => {
        const code = barcodeCarrier(n);
        return code && (d.tracking_number === n || captionNumber(code, d.tracking_text || '') === n);
      });
      const value = exact.length === 1 ? exact[0] :
        drafts.length === 1 && decoded.length === 1 ? decoded[0] : '';
      const code = barcodeCarrier(value);
      if (code) {
        const other = code === 'ANS' ? 'HAL' : 'ANS';
        const caption = captionNumber(code, d.tracking_text || '');
        if ((caption && caption !== value) || captionNumber(other, d.tracking_text || '') ||
            (d.tracking_number && d.tracking_number !== value)) {
          d.tracking_number = '';
          d.barcode_conflict = true;
          d.note = 'Barcode and printed caption disagree. Check the original photo.';
          continue;
        }
        d.carrier = code;
        d.note = d.note.replace(/^Carrier logo\/name is unclear\. Select the carrier after checking the photo\.\s*/, '');
      }
    }
    if (postal.length && canReadLaoPost(d)) {
      const [printed] = laoPostCaptionNumbers(d.tracking_text || '');
      const matched = postal.find(n => n === printed);
      if (!matched && drafts.length === 1 && (printed || postal.length > 1)) {
        postalConflict(d);
        continue;
      }
      if (matched || (drafts.length === 1 && decoded.length === 1)) {
        d.carrier = 'LAOPOST';
        d.tracking_number = matched || postal[0];
        d.decoded_barcode = d.tracking_number;
        if (/could not be confirmed|unreadable|unclear|미인식/i.test(d.note)) {
          d.note = 'Tracking number read from the barcode. Check the other fields against the photo.';
        }
      }
      if (d.carrier === 'LAOPOST') continue;
    }
    const pattern = d.carrier === 'ANS' ? /^\d{13}$/ : d.carrier === 'HAL' ? /^VTE\d{11}$/ : null;
    if (!pattern) {
      if (!d.carrier && !d.tracking_number && drafts.length===1 && decoded.length===1 && !isLaoPostTracking(decoded[0])) {
        d.tracking_number=decoded[0];d.decoded_barcode=decoded[0];
      }
      continue;
    }
    const candidates = decoded.filter(n => pattern.test(n));
    const printed = captionNumber(d.carrier,d.tracking_text || '');
    let value = candidates.find(n => n === printed || n === d.tracking_number);
    if (!value && drafts.length === 1 && candidates.length === 1) {
      const other = printed || d.tracking_number, candidate = candidates[0];
      if (pattern.test(other) && [...candidate].filter((c,i)=>c!==other[i]).length > 1) {
        d.tracking_number = '';
        d.barcode_conflict = true;
        d.note = 'Barcode and printed caption disagree (' + candidate + ' / ' + other + '). Check the original photo.';
      } else value = candidate;
    }
    if (value) {
      d.tracking_number = value;
      d.decoded_barcode = value;
      if (/could not be confirmed|13-digit Anousith|unreadable|unclear|미인식/i.test(d.note)) {
        d.note = 'Tracking number read from the barcode. Check the other fields against the photo.';
      }
    }
  }
}

export function normalizeDrafts(data, decoded = [], cached = false) {
  if (!data || !Array.isArray(data.waybills) || data.waybills.length > MAX_FILES) throw Error('OCR_FAILED');
  const drafts = data.waybills.map(w => ({
    tracking_number: String(w.tracking_number ?? '').replace(/\s/g, '').toUpperCase().slice(0,40),
    carrier: CARRIER_CODES.includes(w.carrier) ? w.carrier : '',
    receiver_name: String(w.receiver_name ?? '').trim().slice(0,160),
    receiver_phone: String(w.receiver_phone ?? '').trim().slice(0,40),
    note: String(w.note ?? '').trim().slice(0,240),
    ...(cached && w.barcode_conflict===true ? {barcode_conflict:true} : {}),
    ...(cached && typeof w.decoded_barcode==='string' ? {decoded_barcode:w.decoded_barcode} : {}),
    ...(Object.hasOwn(w,'carrier_text')?{carrier_text:String(w.carrier_text??'').trim().slice(0,160)}:{}),
    ...(Object.hasOwn(w,'tracking_text')?{tracking_text:String(w.tracking_text??'').trim().slice(0,160)}:{}),
  }));
  for(const d of drafts){
    // Literal logo evidence takes precedence over the model's enum guess.
    // Do not infer a courier from an unbranded 13-digit number.
    if(Object.hasOwn(d,'carrier_text')){
      const brands=printedCarriers(d.carrier_text);
      const evidence=brands.length===1?brands[0]:'';
      if(evidence && d.carrier!==evidence)d.note='Carrier checked against the printed brand. '+d.note;
      d.carrier=evidence;
    }
    if(/(?:included|copied|taken|provided).{0,70}(?:instruction|example)|per (?:developer )?instruction|not actually visible/i.test(d.note)){
      d.tracking_number='';
      if(Object.hasOwn(d,'tracking_text'))d.tracking_text='';
      d.note='Tracking number was not grounded in the image. Read the original label again.';
    }
    if(Object.hasOwn(d,'tracking_text')){
      const printed=d.tracking_text.replace(/\s/g,'').toUpperCase();
      const postal=laoPostCaptionNumbers(d.tracking_text);
      const caption=captionNumber(d.carrier,d.tracking_text);
      if (postal.length && canReadLaoPost(d)) {
        d.carrier = 'LAOPOST';
        if (postal.length === 1) d.tracking_number = postal[0];
        else postalConflict(d);
      }
      else if(caption)d.tracking_number=caption;
      else if (unusablePostalCaption(d)) d.tracking_number='';
      else if(d.carrier==='HAL' && /^(?:HL\d{2}[- ]|\d{3,4}[A-Z]{3}$|020\d{8}$)/.test(d.tracking_number))d.tracking_number='';
      else if(d.tracking_number&&!printed.split(/[|｜]/).includes(d.tracking_number)){
        d.tracking_number='';d.note='The complete tracking number could not be confirmed from the printed barcode caption.';
      }
    }
    if(d.barcode_conflict)d.tracking_number='';
    else if(cached && d.decoded_barcode)applyDecodedNumbers([d],[d.decoded_barcode]);
    d.note=d.note.slice(0,240);
  }
  applyDecodedNumbers(drafts,[...new Set(decoded)]);
  for (const d of drafts) {
    if (!d.carrier && Object.hasOwn(d, 'carrier_text') && !d.barcode_conflict && !d.note.includes('Select the carrier')) {
      d.note = ('Carrier logo/name is unclear. Select the carrier after checking the photo. ' + d.note).slice(0,240);
    }
  }
  // Legacy Anousith labels show account | full tracking, plus a large six-digit suffix.
  for(const d of drafts) if(d.carrier==='ANS'){
    const split=/^\d+[|｜]([0-9]{13})$/.exec(d.tracking_number);
    if(split)d.tracking_number=split[1];
  }
  const fullAns=drafts.filter(d=>d.carrier==='ANS'&&/^\d{13}$/.test(d.tracking_number));
  const seen=new Set();
  return drafts.filter(d=>!(d.carrier==='ANS'&&fullAns.length&&(
    (/^\d{6}$/.test(d.tracking_number)&&fullAns.some(full=>full.tracking_number.endsWith(d.tracking_number)))||
    (/^\d{7}$/.test(d.tracking_number)&&/internal|account|secondary|short number under barcode/i.test(d.note))
  ))).map(d=>{
    if(d.carrier==='ANS'&&!/^\d{13}$/.test(d.tracking_number)){
      d.tracking_number='';if(!d.barcode_conflict)d.note='Read the complete 13-digit Anousith number below the barcode or beside the bill-number label. The left account number and large six-digit suffix are not waybills.';
    }
    return d;
  }).filter(d => {
    const uniqueNumber = (d.carrier === 'ANS' && d.tracking_number) ||
      (d.carrier === 'HAL' && /^VTE\d{11}$/.test(d.tracking_number)) ||
      (d.carrier && d.tracking_number && jtOrMixayCarrier(d.decoded_barcode) === d.carrier) ||
      (d.carrier === 'LAOPOST' && isLaoPostTracking(d.tracking_number));
    if (!uniqueNumber) return true;
    const key = d.carrier + ':' + d.tracking_number;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}
export function validateReviewed(entries, files) {
  if (!Array.isArray(entries) || !entries.length || entries.length > MAX_FILES) throw Error('INVALID_BATCH');
  const seen = new Set();
  for (const e of entries) {
    if (e.confirmed !== true) throw Error('REVIEW_REQUIRED');
    if (e.is_reference_photo !== true) {
      if (!CARRIER_CODES.includes(e.carrier) || !/^[A-Z0-9][A-Z0-9-]{5,39}$/.test(e.tracking_number ?? '')) throw Error('INVALID_TRACKING');
      if(e.carrier==='ANS'&&!/^\d{13}$/.test(e.tracking_number))throw Error('ANS_TRACKING_REQUIRED');
      const key = e.carrier + ':' + e.tracking_number;
      if (seen.has(key)) throw Error('DUPLICATE_TRACKING');
      seen.add(key);
    }
    if (!Array.isArray(e.file_ids) || !e.file_ids.length || e.file_ids.some(id => !files.some(f => f.id === id && f.verified_at))) throw Error('INVALID_IMAGE');
  }
  return entries;
}
