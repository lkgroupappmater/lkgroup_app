import test from 'node:test';
import assert from 'node:assert/strict';
import { readWaybillOcr } from './waybill-ocr.mjs';
const done = (waybills = []) =>
  new Response(JSON.stringify({
    status: 'completed',
    output: [{
      content: [
        { type: 'output_text', text: JSON.stringify({ waybills }) },
      ],
    }],
  }));
const failed = (status, code, type = 'test') =>
  new Response(
    JSON.stringify({
      error: { code, type, message: 'upstream-private' },
    }),
    { status },
  );
async function trial(responses, overrides = {}) {
  const sent = [], logged = [];
  const value = await readWaybillOcr({
    send: async (url, opts) => {
      assert.equal(url, 'https://api.openai.com/v1/responses');
      sent.push(JSON.parse(opts.body));
      const r = responses.shift();
      if (r instanceof Error) throw r;
      return r;
    },
    apiKey: 'test-key',
    preferred: 'gpt-5-mini',
    payload: { instructions: 'example' },
    bytes: new Uint8Array([1, 2, 3]),
    mime: 'image/png',
    hasBarcode: false,
    warn: (...values) => logged.push(values),
    ...overrides,
  });
  assert.doesNotMatch(JSON.stringify(logged), /upstream-private|test-key|data:image|example/);
  return { sent, logged, value };
}
test('independent default and one allowed failover on a removed model', async () => {
  const items = [{ carrier: 'JT', tracking_number: 'JTLA123456789012' }];
  const { sent, value, logged } = await trial([failed(404, 'model_not_found'), done(items)]);
  assert.deepEqual(sent.map((s) => s.model), ['gpt-5.4-mini', 'gpt-5.4-nano']);
  assert.deepEqual(logged, [['waybill_ocr', { stage: 'primary', status: 404, reason: 'OCR_MODEL' }]]);
  assert.deepEqual(value.rows.waybills, items);
  for (const request of sent) {
    assert.equal(request.store, false);
    assert.equal(request.input[0].content[0].image_url, 'data:image/png;base64,AQID');
    assert.ok(!('reasoning' in request));
  }
});
test('do not retry billing, credentials, malformed input or request rate failures', async () => {
  for (
    const [status, code, expected] of [
      [401, 'invalid_api_key', 'OCR_AUTH'],
      [403, 'forbidden', 'OCR_AUTH'],
      [400, 'invalid_image', 'OCR_REQUEST'],
      [429, 'rate_limit_exceeded', 'OCR_RATE_LIMIT'],
      [429, 'insufficient_quota', 'OCR_QUOTA'],
      [429, 'project_spend_limit_exceeded', 'OCR_QUOTA'],
      [429, 'credit_balance_exhausted', 'OCR_QUOTA'],
    ]
  ) {
    const { sent, value } = await trial([failed(status, code)]);
    assert.equal(value.error, expected);
    assert.equal(sent.length, 1);
  }
});
test('valid empty label results, transient errors and paper fallback are bounded', async () => {
  assert.equal((await trial([done()])).sent.length, 1);
  assert.equal((await trial([failed(503, 'busy')], { hasBarcode: true })).sent.length, 1);
  const response = await trial([new Error('upstream-private'), done()], { preferred: 'gpt-5.4-nano' });
  assert.deepEqual(response.sent.map((x) => x.model), ['gpt-5.4-nano', 'gpt-5.4-mini']);
  const both = await trial([failed(404, 'model_not_found'), failed(404, 'model_not_found')]);
  assert.equal(both.value.error, 'OCR_MODEL');
  assert.equal(both.sent.length, 2);
  const bad = await trial([new Response('nonsense'), new Response(JSON.stringify({ output_text: 'null' }))]);
  assert.equal(bad.value.error, 'OCR_RESPONSE');
});
