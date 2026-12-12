import { consult, authenticatedUser } from './consult.ts';
import { translateRequest } from './translate.ts';
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      'Content-Type': 'application/json; charset=utf-8',
    },
  });
}

function outputText(data: Record<string, unknown>): string {
  if (typeof data.output_text === 'string') return data.output_text;
  const output = Array.isArray(data.output)
    ? data.output as Record<string, unknown>[]
    : [];
  for (const item of output) {
    const content = Array.isArray(item.content)
      ? item.content as Record<string, unknown>[]
      : [];
    for (const block of content) {
      if (block.type === 'output_text' && typeof block.text === 'string') {
        return block.text;
      }
    }
  }
  return '';
}

async function callOpenAi(body: Record<string, unknown>) {
  const apiKey = Deno.env.get('OPENAI_API_KEY') ?? '';
  const model = Deno.env.get('OPENAI_MODEL') ?? 'gpt-5-mini';
  if (!apiKey) throw new Error('OPENAI_API_KEY is not configured.');
  const response = await fetch('https://api.openai.com/v1/responses', {
    method: 'POST',
    signal: AbortSignal.timeout(90000),
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ model, ...body }),
  });
  const data = await response.json();
  if (!response.ok) {
    throw new Error(String(data?.error?.message ?? `OpenAI ${response.status}`));
  }
  return data as Record<string, unknown>;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') return json(405, { error: 'POST only' });
  if (!(req.headers.get('authorization') ?? '').trim()) {
    return json(401, { error: 'Authorization required' });
  }

  let userId: string;
  try { userId = await authenticatedUser(req); }
  catch { return json(401, { error: 'Sign in with an active, approved account.' }); }
  try {
    const body = await req.json() as Record<string, unknown>;
    const mode = String(body.mode ?? '');
    if (mode === 'translate') {
      const result = await translateRequest(body, req.headers.get('authorization')!);
      return json(result.status, result.body);
    }

    if (mode === 'consult') {
      return json(200, await consult(req, body, callOpenAi, outputText, userId));
    }
    return json(400, { error: 'Unsupported mode.' });
  } catch (error) {
    return json(500, {
      error: error instanceof Error ? error.message : String(error),
    });
  }
});

