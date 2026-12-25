import { Buffer } from 'node:buffer';

// This service has its own tested vision models. Changes to the general
// assistant's model must not disable waybill intake for all carriers.
const PRIMARY = 'gpt-5.4-mini';
const BACKUP = 'gpt-5.4-nano';
const billing = new Set([
  'insufficient_quota',
  'billing_hard_limit_reached',
  'credit_balance_exhausted',
  'organization_spend_limit_exceeded',
  'project_spend_limit_exceeded',
  'api_key_spend_limit_exceeded',
  'organization_usage_limit_exceeded',
]);

function failure(status, error) {
  if (billing.has(error?.code) || billing.has(error?.type)) return 'OCR_QUOTA';
  if (status === 429) return 'OCR_RATE_LIMIT';
  if (status === 401 || status === 403) return 'OCR_AUTH';
  if (error?.code === 'model_not_found' || error?.code === 'model_deprecated') return 'OCR_MODEL';
  if (status >= 500 || status === 408) return 'OCR_UNAVAILABLE';
  return 'OCR_REQUEST';
}

// The only upstream metadata logged is the stage, status and a local reason.
// Never put API credentials, images, signed URLs, OCR text or raw errors in logs.
export async function readWaybillOcr({ send, apiKey, preferred, payload, bytes, mime, hasBarcode, warn }) {
  const first = preferred === BACKUP ? BACKUP : PRIMARY;
  const models = [first, first === PRIMARY ? BACKUP : PRIMARY];
  const image_url = 'data:' + mime + ';base64,' + Buffer.from(bytes).toString('base64');
  const input = [{ role: 'user', content: [{ type: 'input_image', image_url, detail: 'high' }] }];
  for (const [index, model] of models.entries()) {
    let reason = 'OCR_UNAVAILABLE', status = 0;
    try {
      const response = await send('https://api.openai.com/v1/responses', {
        method: 'POST',
        signal: AbortSignal.timeout(40000),
        headers: { Authorization: 'Bearer ' + apiKey, 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...payload, model, input, store: false }),
      });
      status = response.status;
      const data = await response.json().catch(() => null);
      if (!response.ok || data?.error) reason = failure(status, data?.error);
      else {
        reason = 'OCR_RESPONSE';
        const text = data?.output_text || (data?.output || []).flatMap((o) => o.content || [])
          .filter((c) => c.type === 'output_text').map((c) => c.text || '').join('');
        const parsed = JSON.parse(text);
        if (
          (!data.status || data.status === 'completed') && Array.isArray(parsed?.waybills) &&
          parsed.waybills.length <= 50 && parsed.waybills.every((w) =>
            w && typeof w === 'object' && !Array.isArray(w)
          )
        ) {
          return { rows: parsed };
        }
      }
    } catch { /* classify a timeout or invalid output without logging content */ }
    warn('waybill_ocr', { stage: index === 0 ? 'primary' : 'backup', status, reason });
    // Never retry quota, permission or rate-limit errors. If a physical
    // barcode can cover a temporary outage, avoid a second paid request.
    if (
      index ||
      !(reason === 'OCR_MODEL' || (!hasBarcode && ['OCR_UNAVAILABLE', 'OCR_RESPONSE'].includes(reason)))
    ) {
      return { error: reason };
    }
  }
  return { error: 'OCR_UNAVAILABLE' };
}
