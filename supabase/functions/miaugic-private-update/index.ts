import { handler } from './broker.mjs';
Deno.serve(handler({
  url: Deno.env.get('SUPABASE_URL'),
  key: Deno.env.get('SUPABASE_ANON_KEY'),
  allowed: Deno.env.get('MIAUGIC_UPDATE_ALLOWED_USER_IDS'),
  token: Deno.env.get('MIAUGIC_UPDATE_GITHUB_READ_TOKEN'),
}));
