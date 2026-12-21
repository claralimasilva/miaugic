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

function respond(status, payload) {
  return Response.json(payload, { status, headers: { "Cache-Control": "private, no-store" } });
}

export function makeHandler(config, http = fetch, now = Date.now) {
  const cache = new Map();
  const pending = new Map();
  const usage = new Map();
  let window = 0;
  let calls = 0;
  const allow = new Set((config.allow || "").split(",").map((uid) => uid.trim().toLowerCase()).filter((uid) => uuid.test(uid)));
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
      user = user.toLowerCase();
    } catch {
      return respond(503, { error: "pricing_unavailable" });
    }
    let query;
    try {
      const raw = await readJson(request, 1024);
      const name = typeof raw?.name === "string" ? raw.name.normalize("NFC").trim() : "";
      const edition = typeof raw?.edition === "string" ? raw.edition.toUpperCase() : "";
      const collectorNumber = typeof raw?.collectorNumber === "string" ? raw.collectorNumber.toUpperCase() : "";
      const finish = raw?.finish;
      if (!name || name.length > 120 || /[\u0000-\u001f\u007f]/.test(name) ||
          !/^[A-Z0-9-]{2,12}$/.test(edition) || !/^[0-9][0-9A-Z-]{0,15}$/.test(collectorNumber) ||
          !["normal", "foil"].includes(finish)) throw Error("invalid");
      query = { name, edition, collectorNumber, finish };
    } catch {
      return respond(400, { error: "invalid_printing" });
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
          body: JSON.stringify({ game: "magic", card: query.name, edition: query.edition, number: query.collectorNumber, offers_limit: 0 }),
        });
        if (!answer.ok) throw Error("provider unavailable");
        const time = now();
        const value = { ...quoteFromReef(await readJson(answer, 512 * 1024), query), observedAt: new Date(time).toISOString() };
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
