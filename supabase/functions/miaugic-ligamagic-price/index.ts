import { makeHandler } from "./handler.mjs";
const perWorker = Number(Deno.env.get("MIAUGIC_PRICE_CALLS_PER_HOUR") || "0");
Deno.serve(makeHandler({
  bestEnabled: Deno.env.get("MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED") === "true",
  enabled: Deno.env.get("MIAUGIC_LIGAMAGIC_PRICES_ENABLED") === "true",
  key: Deno.env.get("MIAUGIC_REEFAPI_KEY") || "",
  allow: Deno.env.get("MIAUGIC_PRICE_ALLOWED_USERS") || "",
  budget: Number.isSafeInteger(perWorker) && perWorker >= 1 && perWorker <= 50 ? perWorker : 0,
  supabase: Deno.env.get("SUPABASE_URL") || "",
  anon: Deno.env.get("SUPABASE_ANON_KEY") || "",
}));
