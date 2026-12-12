// Content management uses LK Group's translation service. The URL is fixed so
// credentials for Supabase can only be relayed to the company-controlled host.
const endpoint = 'https://lkgrouptrading.com/api/translate';
const supported = new Set(['ko', 'en', 'lo']);
const managedFields = new Set(['route', 'origin', 'destination', 'status', 'detail', 'title', 'content', 'summary', 'body']);
const encoding = new TextEncoder();
const maxChunkBytes = 384;
const laoWords = new Intl.Segmenter('lo', {granularity:'word'});

type Piece = {text: string; translate: boolean; language: string};
type Fetcher = typeof fetch;

function detectLanguage(text: string): string {
  if (/[가-힣ㄱ-ㅎㅏ-ㅣ]/u.test(text)) return 'ko';
  if (/[\u0e80-\u0eff]/u.test(text)) return 'lo';
  return 'en';
}

// Keep punctuation and sentence boundaries where possible. Newlines and whitespace
// at chunk boundaries are copied explicitly, independently of the inference model.
function splitLine(line: string, language: string, target: string): Piece[] {
  const result: Piece[] = [];
  function append(text: string, translate: boolean) {
    if (text) result.push({text, translate, language});
  }
  while (line.length) {
    const leading = line.match(/^\s+/u)?.[0] || '';
    if (leading) {
      append(leading, false);
      line = line.slice(leading.length);
      continue;
    }
    let end = 0, size = 0, lastWord = 0, lastSentence = 0;
    for (const char of line) {
      const bytes = encoding.encode(char).length;
      if (size + bytes > maxChunkBytes) break;
      if (/\s/u.test(char)) {
        lastWord = end;
        if (/[.!?。！？]$/u.test(line.slice(0, end))) lastSentence = end;
      }
      size += bytes;
      end += char.length;
    }
    let cut = end === line.length ? end : lastSentence || lastWord || end;
    if (language === 'lo' && end < line.length && !lastWord) {
      for (const {index} of laoWords.segment(line.slice(0,end+16))) {
        if (index > end) break;
        if (index) cut = index;
      }
    }
    const chunk = line.slice(0, cut);
    line = line.slice(cut);
    const text = chunk.trimEnd();
    const sourceScript = language === 'en' ? /[a-z]/i : language === 'ko' ? /[가-힣ㄱ-ㅎㅏ-ㅣ]/u : /[\u0e80-\u0eff]/u;
    const needsModel = language !== target && sourceScript.test(text) && !/^https?:\/\/\S+$/iu.test(text);
    append(text, needsModel);
    append(chunk.slice(text.length), false);
    if (needsModel && line && target !== 'lo' && !/^\s/u.test(line) && text.length === chunk.length) {
      append(' ', false);
    }
  }
  return result;
}

function parts(value: string, explicit: string, target: string): Piece[] {
  const source = explicit || detectLanguage(value);
  // Links must remain exact even when their encoded length exceeds a model input.
  return value.split(/(\r\n|\r|\n|https?:\/\/[^\s<>]+)/iu).flatMap(part =>
    /^(?:[\r\n]+|https?:\/\/)/iu.test(part)
      ? [{text:part, translate:false, language:source}]
      : splitLine(part, source, target)
  );
}

export async function translateRequest(
  body: Record<string, unknown>,
  authorization: string,
  request: Fetcher = fetch,
): Promise<{status: number; body: Record<string, unknown>}> {
  const target = String(body.target_language ?? 'ko');
  const source = String(body.source_language ?? '');
  if (!supported.has(target) || (source && !supported.has(source))) {
    return {status:400, body:{error:'Unsupported translation language.'}};
  }
  const texts = body.texts;
  if (!Array.isArray(texts) || texts.length > 30 ||
      texts.some(text => typeof text !== 'string') ||
      texts.reduce((sum, text) => sum + text.length, 0) > 120000) {
    return {status:400, body:{error:'Expected up to 30 text fields with at most 120,000 characters in total.'}};
  }
  const fields = Array.isArray(body.text_fields) ? body.text_fields : [];
  // Released clients need a nonempty result before their first database write.
  // The content triggers recognize these exact original strings and keep missing
  // translations eligible for repair. New clients explicitly opt out of this branch.
  const legacy = body.allow_deferred !== false && fields.length > 0 && fields.length === texts.length &&
    fields.every(field => typeof field === 'string' && managedFields.has(field)) &&
    ['en', 'lo'].includes(target) && texts.some(text => detectLanguage(text) === 'ko') &&
    texts.every((text, i) => !text.trim() || detectLanguage(text) === 'ko' ||
      (fields[i] === 'status' && /^[a-z_ -]{1,40}$/i.test(text)) || !/\p{Letter}/u.test(text));
  const items = (texts as string[]).map(text => parts(text, source, target));
  const jobs: {source:string; pieces:Piece[]}[] = [];
  const groups = new Map<string, Piece[]>();
  for (const piece of items.flat()) if (piece.translate) {
    const group = groups.get(piece.language) || [];
    group.push(piece);
    groups.set(piece.language, group);
  }
  for (const [language, group] of groups) {
    for (let i=0; i<group.length; i+=8) jobs.push({source:language, pieces:group.slice(i,i+8)});
  }
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 95000);
  let next = 0;
  async function worker() {
    while (!controller.signal.aborted && next < jobs.length) {
      const job = jobs[next++];
      const response = await request(endpoint, {
        method:'POST', redirect:'error', signal:controller.signal,
        headers:{Authorization:authorization, 'Content-Type':'application/json'},
        body:JSON.stringify({source_lang:job.source, target_lang:target, texts:job.pieces.map(block=>block.text)}),
      });
      if (!response.ok) throw new Error('Unavailable');
      const {translations} = await response.json();
      if (!Array.isArray(translations) || translations.length !== job.pieces.length) throw new Error('Invalid size');
      for (const [i, block] of job.pieces.entries()) {
        const value = translations[i];
        if (typeof value !== 'string' || !value.trim() || /[\r\n]/u.test(value.trim())) throw new Error('Invalid translation');
        if (target !== 'ko' && value.trim() === block.text && /[가-힣]{2}/u.test(block.text)) throw new Error('Untranslated source');
        if (target === 'lo' && /[\u0e01-\u0e5b]/u.test(value) && !/[\u0e80-\u0eff]/u.test(value)) throw new Error('Incorrect translation language');
        block.text = value.trim();
      }
    }
  }
  try {
    await Promise.all(Array.from({length:Math.min(2, jobs.length)}, worker));
    if (controller.signal.aborted) throw new Error('Unavailable');
    const translations = items.map(item => item.map(block => block.text).join(''));
    for (const [i, value] of translations.entries()) {
      if (['title','route','status','origin','destination'].includes(fields[i]) &&
          value.length > texts[i].length * 8 + 80) throw new Error('Unexpected heading expansion');
    }
    return {status:200, body:{translations}};
  } catch {
    controller.abort();
    if (legacy) return {status:200, body:{deferred:true, translations:texts}};
    return {status:503, body:{deferred:true, error:'Translation is temporarily unavailable.'}};
  } finally {
    clearTimeout(timeout);
  }
}
