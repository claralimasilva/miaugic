import { makeHandler } from "./handler.mjs";
import { createReefCache } from "../_shared/reef_cache.mjs";
const supabase = Deno.env.get("SUPABASE_URL") || "";
let reefCache;
try {
  const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  // Missing or invalid service credentials never enable best-edition quotes.
  if (secret && /^https:\/\/[a-z0-9]+\.supabase\.co$/.test(supabase)) {
    reefCache = createReefCache({ url: supabase, secret });
  }
} catch { /* Leave the pilot unavailable. */ }
const perWorker = Number(Deno.env.get("MIAUGIC_PRICE_CALLS_PER_HOUR") || "0");
Deno.serve(makeHandler({
  reefCache,
  bestEnabled: Deno.env.get("MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED") === "true",
  enabled: Deno.env.get("MIAUGIC_LIGAMAGIC_PRICES_ENABLED") === "true",
  key: Deno.env.get("MIAUGIC_REEFAPI_KEY") || "",
  allow: Deno.env.get("MIAUGIC_PRICE_ALLOWED_USERS") || "",
  budget: Number.isSafeInteger(perWorker) && perWorker >= 1 && perWorker <= 50 ? perWorker : 0,
  supabase,
  anon: Deno.env.get("SUPABASE_ANON_KEY") || "",
}));
