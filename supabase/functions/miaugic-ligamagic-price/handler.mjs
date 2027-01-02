// Call only after Supabase Auth has verified this exact bearer and returned its user.
// Prevent the dedicated Viagens OAuth token from using this unrelated service.
function outsideViagensOAuth(authorization,verifiedId) {
  try {
    if(typeof authorization!=="string"||!authorization.startsWith("Bearer "))return false;
    const p=authorization.slice(7).split(".");
    if(p.length!==3||!p[1]||!/^[A-Za-z0-9_-]+$/.test(p[1]))return false;
    const b=p[1].replace(/-/g,"+").replace(/_/g,"/");
    const claims=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(b.padEnd(Math.ceil(b.length/4)*4,"=")),c=>c.charCodeAt(0))));
    return claims.sub===verifiedId && claims.client_id!=="3bee197a-a755-40b8-aee8-c755012e040e";
  }catch{return false;}
}
const upstream = "https://api.reefapi.com/ligamagic/v1/card";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function readJson(message, maximum) {
  const reader = message.body?.getReader();
  if (!reader) throw Error("missing body");
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let bytes = 0;
  let text = "";
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      bytes += value.length;
      if (bytes > maximum) throw Error("oversized body");
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } finally {
    await reader.cancel().catch(() => {});
  }
}

export function quoteFromReef(result, { edition, collectorNumber, finish, name }) {
  if (result?.ok !== true || !Array.isArray(result.data?.editions)) throw Error("unsupported quote response");
  const canonical = (title) => typeof title === "string" ? title.normalize("NFC").trim().toLowerCase() : "";
  const card = result.data.card;
  const exactTitle = [card?.name, card?.name_en].some((title) => canonical(title) === canonical(name));
  const exact = exactTitle ? result.data.editions.filter((item) =>
    typeof item?.edition_code === "string" &&
    item.edition_code.toUpperCase() === edition &&
    (typeof item.number === "string" || Number.isSafeInteger(item.number)) &&
    String(item.number).toUpperCase() === collectorNumber
  ) : [];
  let priceCents = null;
  if (exact.length === 1) {
    const rows = exact[0].price_guide;
    if (!Array.isArray(rows)) throw Error("unsupported price guide");
    const quote = rows.filter((entry) => typeof entry?.finish === "string" && entry.finish.toLowerCase() === finish);
    if (quote.length === 1) {
      const value = quote[0].min_brl;
      const cents = Math.round(Number(value) * 100);
      if (typeof value === "number" && cents > 0 && cents <= 100000000 &&
          Math.abs(value * 100 - cents) < 0.00001) priceCents = cents;
    }
  }
  const url = new URL("https://www.ligamagic.com.br/");
  url.search = new URLSearchParams({ view: "cards/card", card: name }).toString();
  return { schema: 1, currency: "BRL", priceCents, url: url.href };
}

const editionCode = /^[A-Z0-9-]{2,12}$/;
const printingNumber = /^[0-9][0-9A-Z-]{0,15}$/;
const finishes = ["normal", "foil"];

function safeLabel(value) {
  if (typeof value !== "string") return "";
  const label = value.normalize("NFC").trim();
  return label && label.length <= 120 &&
    !/[\p{Cc}\p{Cf}]/u.test(label) ? label : "";
}

export function bestQuoteFromReef(result, { finish, name }) {
  if (result?.ok !== true || !Array.isArray(result.data?.editions)) {
    throw Error("unsupported quote response");
  }
  const canonical = (value) => safeLabel(value).toLowerCase();
  const title = canonical(name);
  const card = result.data.card;
  const exact = title && [card?.name, card?.name_en].some((value) => canonical(value) === title);
  const printingCounts = new Map();
  const candidates = [];
  if (exact) for (const item of result.data.editions) {
    const code = typeof item?.edition_code === "string" ? item.edition_code.toUpperCase() : "";
    const number = typeof item?.number === "string" || Number.isSafeInteger(item?.number)
      ? String(item.number).toUpperCase() : "";
    const label = safeLabel(item?.edition_name);
    if (!/^[A-Z0-9]{2,12}$/.test(code) || !printingNumber.test(number)) continue;
    const key = code + ":" + number;
    printingCounts.set(key, (printingCounts.get(key) || 0) + 1);
    if (!label || !Array.isArray(item.price_guide)) continue;
    const rows = item.price_guide.filter((entry) => canonical(entry?.finish) === finish);
    if (rows.length !== 1) continue;
    const value = rows[0].min_brl;
    if (typeof value !== "number") continue;
    const cents = Math.round(value * 100);
    if (cents > 0 && cents <= 100000000 && Math.abs(value * 100 - cents) < 0.00001) {
      candidates.push({ priceCents: cents, code, number, label, key });
    }
  }
  const cheapest = candidates.filter((row) => printingCounts.get(row.key) === 1)
    .sort((a, b) => a.priceCents - b.priceCents ||
      (a.code < b.code ? -1 : a.code > b.code ? 1 : 0) ||
      (a.number < b.number ? -1 : a.number > b.number ? 1 : 0))[0];
  const url = new URL("https://www.ligamagic.com.br/");
  url.search = new URLSearchParams({ view: "cards/card", card: name }).toString();
  return {
    schema: 2,
    mode: "cheapest_edition",
    currency: "BRL",
    finish,
    name,
    priceCents: cheapest?.priceCents ?? null,
    edition: cheapest ? { code: cheapest.code, number: cheapest.number, name: cheapest.label } : null,
    url: url.href,
  };
}

function respond(status, payload) {
  return Response.json(payload, { status, headers: { "Cache-Control": "private, no-store" } });
}

async function bestCacheKey(name) {
  const key = new TextEncoder().encode("miaugic:reef:cheapest-edition:v2\u0000" + name.toLowerCase());
  const digest = await globalThis.crypto.subtle.digest("SHA-256", key);
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function fromPriceGuide(result, name) {
  const side = (finish) => {
    const { priceCents, edition } = bestQuoteFromReef(result, { name, finish });
    return { priceCents, edition };
  };
  return { normal: side("normal"), foil: side("foil") };
}

function respondBest(query, lookup) {
  if (!lookup.quote) return respond(lookup.status, { error: lookup.error });
  const url = new URL("https://www.ligamagic.com.br/");
  url.search = new URLSearchParams({ view: "cards/card", card: query.name }).toString();
  if (query.finish === "both") {
    return respond(200, {
      schema: 3, mode: "cheapest_edition", currency: "BRL", name: query.name,
      prices: { normal: lookup.quote.normal, foil: lookup.quote.foil },
      url: url.href, observedAt: lookup.quote.observedAt, stale: lookup.stale,
    });
  }
  const { priceCents, edition } = lookup.quote[query.finish];
  return respond(200, {
    schema: 2, mode: "cheapest_edition", currency: "BRL",
    name: query.name, finish: query.finish, priceCents, edition,
    url: url.href, observedAt: lookup.quote.observedAt, stale: lookup.stale,
  });
}

export function makeHandler(config, http = fetch, now = Date.now) {
  const cache = new Map();
  const pending = new Map();
  const usage = new Map();
  let window = 0;
  let calls = 0;
  const durable = config.reefCache;
  const bestReady = config.bestEnabled === true && config.budget > 0 &&
    typeof durable?.claim === "function" && typeof durable?.finish === "function";
  const bestPending = new Map();
  const allow = new Set((config.allow || "").split(",").map((uid) => uid.trim().toLowerCase()).filter((uid) => uuid.test(uid)));
  function report(outcome) {
    try {
      (config.reefDiagnostic ?? console.info)("reef_best_quote", outcome);
    } catch {
      // Diagnostics never affect pricing, storage or quota.
    }
  }
  async function getBest(cardKey, query) {
    // Storage errors abort before any provider request. The SQL claim atomically
    // reserves budget and grants one time-limited, fenced worker lease.
    const slot = await durable.claim(cardKey);
    if (slot.state === "hit") return { quote: slot.quote, stale: false };
    const old = slot.quote ? { quote: slot.quote, stale: true } : null;
    if (slot.state === "pending") return old ?? { status: 409, error: "pricing_pending" };
    if (slot.state === "capped") return old ?? { status: 429, error: "pricing_limit" };
    if (slot.state !== "claimed" || !slot.claimToken) throw Error("missing lease");
    let pair;
    let failure = "transport_error";
    try {
      const answer = await http(upstream, {
        method: "POST", redirect: "error", signal: AbortSignal.timeout(15_000),
        headers: { "Content-Type": "application/json", "x-api-key": config.key },
        body: JSON.stringify({ game: "magic", card: query.name, offers_limit: 0 }),
      });
      if (!answer.ok) {
        failure = answer.status === 429 ? "http_429"
          : answer.status >= 500 ? "http_5xx"
          : answer.status >= 400 ? "http_4xx" : "http_other";
        throw Error("provider unavailable");
      }
      failure = "invalid_response";
      const payload = await readJson(answer, 512 * 1024);
      pair = fromPriceGuide(payload, query.name);
      if (pair.normal.priceCents === null && pair.foil.priceCents === null) {
        const canonical = (value) => safeLabel(value).toLowerCase();
        const card = payload.data?.card;
        report([card?.name, card?.name_en].some((value) =>
          canonical(value) === canonical(query.name))
          ? "no_valid_edition" : "title_mismatch");
      }
    } catch (error) {
      report(error?.name === "TimeoutError" || error?.name === "AbortError"
        ? "timeout" : failure);
      // The durable reservation is never refunded. Do not return uncommitted data.
      await durable.finish(cardKey, slot.claimToken, null).catch(() => {});
      return old ?? { status: 503, error: "pricing_unavailable" };
    }
    const empty = pair.normal.priceCents === null && pair.foil.priceCents === null;
    try {
      if (!await durable.finish(cardKey, slot.claimToken, empty ? null : pair)) {
        return old ?? { status: 503, error: "pricing_unavailable" };
      }
      if (empty) {
        return old ?? { quote: { ...pair, observedAt: new Date(now()).toISOString() }, stale: false };
      }
      // Use the durable record (including its database-owned timestamp).
      const saved = await durable.claim(cardKey);
      if (saved.state === "hit" && saved.quote) return { quote: saved.quote, stale: false };
    } catch {
      // No direct provider fallback and no second paid retry on failed commit.
    }
    return old ?? { status: 503, error: "pricing_unavailable" };
  }

  return async (request) => {
    if (request.method !== "POST") return respond(405, { error: "method_not_allowed" });
    if (!config.enabled || !config.key || !allow.size ||
        !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(config.supabase) || !config.anon) {
      return respond(503, { error: "pricing_unavailable" });
    }
    const auth = request.headers.get("Authorization") || "";
    if (!/^Bearer [A-Za-z0-9._-]{32,8192}$/.test(auth)) return respond(401, { error: "unauthorized" });
    let user;
    try {
      const identity = await http(config.supabase + "/auth/v1/user", {
        headers: { apikey: config.anon, Authorization: auth },
        redirect: "error", signal: AbortSignal.timeout(5000),
      });
      if (!identity.ok) return respond(401, { error: "unauthorized" });
      user = (await readJson(identity, 32768)).id;
      if (typeof user !== "string" || !allow.has(user.toLowerCase())) return respond(403, { error: "forbidden" });
      if (!outsideViagensOAuth(auth,user)) return respond(403,{error:"forbidden"});
      user = user.toLowerCase();
    } catch {
      return respond(503, { error: "pricing_unavailable" });
    }
    let query;
    try {
      const raw = await readJson(request, 1024);
      if (raw?.mode === "pilot_access") {
        if (Object.keys(raw).length !== 1) throw Error("invalid");
        return respond(200, {
          available: bestReady,
        });
      }
      const name = typeof raw?.name === "string" ? raw.name.normalize("NFC").trim() : "";
      const edition = typeof raw?.edition === "string" ? raw.edition.toUpperCase() : "";
      const collectorNumber = typeof raw?.collectorNumber === "string" ? raw.collectorNumber.toUpperCase() : "";
      const finish = raw?.finish;
      if (!safeLabel(name) ||
          !(finishes.includes(finish) || (raw.mode === "cheapest_edition" && finish === "both"))) {
        throw Error("invalid");
      }
      if (raw.mode === "cheapest_edition") {
        if (raw.edition !== undefined || raw.collectorNumber !== undefined) throw Error("invalid");
        query = { name, finish, mode: raw.mode };
      } else {
        if (raw.mode !== undefined || !editionCode.test(edition) || !printingNumber.test(collectorNumber)) {
          throw Error("invalid");
        }
        query = { name, edition, collectorNumber, finish };
      }
    } catch {
      return respond(400, { error: "invalid_printing" });
    }
    const best = query.mode === "cheapest_edition";
    // Never let the legacy exact-printing route bypass the pilot budget.
    if (best ? !bestReady : config.bestEnabled === true) {
      return respond(503, { error: "pricing_unavailable" });
    }
    if (best) {
      try {
        const cardKey = await bestCacheKey(query.name);
        if (!bestPending.has(cardKey)) {
          if (bestPending.size >= 3) return respond(429, { error: "pricing_limit" });
          bestPending.set(cardKey, getBest(cardKey, query).finally(() => bestPending.delete(cardKey)));
        }
        return respondBest(query, await bestPending.get(cardKey));
      } catch {
        return respond(503, { error: "pricing_unavailable" });
      }
    }
    const clock = now();
    const period = Math.floor(clock / 3600000);
    if (period !== window) {
      window = period;
      calls = 0;
      usage.clear();
    }
    const key = JSON.stringify(query);
    const saved = cache.get(key);
    if (saved && clock - saved.time < 60 * 60000) return respond(200, saved.value);
    if (!pending.has(key)) {
      const count = usage.get(user) ?? 0;
      if (calls >= config.budget || count >= 6 || pending.size >= 3) return respond(429, { error: "pricing_limit" });
      calls++;
      usage.set(user, count + 1);
      pending.set(key, (async () => {
        const answer = await http(upstream, {
          method: "POST", redirect: "error", signal: AbortSignal.timeout(9000),
          headers: { "Content-Type": "application/json", "x-api-key": config.key },
          body: JSON.stringify({
            game: "magic", card: query.name,
            edition: query.edition, number: query.collectorNumber,
            offers_limit: 0,
          }),
        });
        if (!answer.ok) throw Error("provider unavailable");
        const time = now();
        const payload = await readJson(answer, 512 * 1024);
        const observedAt = new Date(time).toISOString();
        const value = { ...quoteFromReef(payload, query), observedAt };
        if (cache.size >= 100) cache.delete(cache.keys().next().value);
        cache.set(key, { time, value });
        return value;
      })().finally(() => pending.delete(key)));
    }
    try {
      return respond(200, await pending.get(key));
    } catch {
      return respond(503, { error: "pricing_unavailable" });
    }
  };
}
