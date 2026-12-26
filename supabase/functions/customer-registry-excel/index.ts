import { serveExcel } from './service.mjs';

// Tokens are verified by Auth before any service-role lookup. Every RPC checks
// the live admin status again. Keep service credentials in the runtime only.
Deno.serve((req: Request) =>
  serveExcel(req, {
    url: Deno.env.get('SUPABASE_URL'),
    secret: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
  })
);
