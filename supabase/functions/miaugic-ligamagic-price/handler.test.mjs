import test from "node:test";
import assert from "node:assert/strict";
import { bestQuoteFromReef, makeHandler, quoteFromReef } from "./handler.mjs";
import { createReefCache } from "../_shared/reef_cache.mjs";
const testBearer=(sub,client_id)=>"Bearer eyJhbGciOiJFUzI1NiJ9."+Buffer.from(JSON.stringify({sub,...(client_id?{client_id}:{})})).toString("base64url")+".fixture-signature";
const query = { name: "Lightning Bolt", edition: "M10", collectorNumber: "146", finish: "foil" };
// Synthetic values in the shape observed in the public Lightning Bolt demo.
const sample = { ok: true, data: {
  game: "magic", site: "ligamagic",
  card: { card_id: 45, name: "Raio", name_en: "Lightning Bolt" },
  editions: [
    { edition_code: "m10", number: "146", price_guide: [
      { finish: "Normal", finish_id: 0, min_brl: 7, avg_brl: 13.1, max_brl: 21.75 },
      { finish: "Foil", finish_id: 2, min_brl: 32.99, avg_brl: 37.78, max_brl: 45 },
    ] },
    { edition_code: "xyz", number: "146", price_guide: [{ finish: "Foil", min_brl: 1 }] },
  ],
  offers: [{ price_brl: 0.01 }],
} };
test("exact collector number, set and finish only", () => {
  assert.equal(quoteFromReef(sample, query).priceCents, 3299);
  assert.equal(quoteFromReef(sample, { ...query, finish: "normal" }).priceCents, 700);
  assert.equal(quoteFromReef(sample, { ...query, collectorNumber: "0146" }).priceCents, null);
  assert.equal(quoteFromReef(sample, { ...query, edition: "QQQ" }).priceCents, null);
  assert.equal(quoteFromReef({ ...sample, data: { ...sample.data, editions: [...sample.data.editions, sample.data.editions[0]] } }, query).priceCents, null);
  assert.equal(quoteFromReef(sample, { ...query, name: "Wrong card" }).priceCents, null);
  assert.equal(quoteFromReef(sample, { ...query, name: "Raio" }).priceCents, 3299);
  const onlyNormal = { ...sample, data: { ...sample.data, editions: [
    { ...sample.data.editions[0], price_guide: [sample.data.editions[0].price_guide[0]] },
  ] } };
  assert.equal(quoteFromReef(onlyNormal, query).priceCents, null);
  assert.throws(() => quoteFromReef({ ok: true, data: {} }, query));
});
test("auth, upstream isolation, cache, rate budget", async () => {
  const uid = "99999999-9999-4999-8999-999999999999";
  let used = 0;
  const handle = makeHandler({ enabled: true, key:"fixture-only", supabase:"https://fixture.supabase.co", anon:"fixture", allow:uid, budget:1 }, async (url, params) => {
    if (url.endsWith("/auth/v1/user")) return Response.json({ id: uid });
    used++;
    assert.equal(url, "https://api.reefapi.com/ligamagic/v1/card");
    assert.equal(params.redirect, "error");
    assert.equal(params.headers.Authorization, undefined);
    assert.deepEqual(JSON.parse(params.body), { game:"magic", card:"Lightning Bolt", edition:"M10", number:"146", offers_limit:0 });
    return Response.json(sample);
  });
  const input = (body, authorized = true) => new Request("https://fixture.supabase.co/functions/v1/miaugic-ligamagic-price", {
    method:"POST", headers: authorized ? {Authorization:testBearer(uid)} : {}, body:JSON.stringify(body),
  });
  assert.equal((await handle(input(query, false))).status, 401);
  const reply = await handle(input(query));
  assert.equal(reply.status, 200);
  assert.equal((await reply.json()).priceCents, 3299);
  assert.equal((await handle(input(query))).status, 200);
  assert.equal((await handle(input({ ...query, finish:"normal" }))).status, 429);
  assert.equal(used, 1);
});

const allEditions = { ...sample, data: { ...sample.data, editions: [
  { edition_code: "def", number: "9", edition_name: "Second",
    price_guide: [{ finish: "Normal", min_brl: 9 }, { finish: "Foil", min_brl: 3 }] },
  { edition_code: "ABC", number: "123", edition_name: "First",
    price_guide: [{ finish: "Normal", min_brl: 7.5 }, { finish: "Foil", min_brl: 3 },
      { finish: "Foil Especial Foil Etched", min_brl: 0.01 }] },
  { edition_code: "not?a#set", number: "9", edition_name: "Malformed",
    price_guide: [{ finish: "Foil", min_brl: 0.02 }] },
  { edition_code: "GHI", number: 3, edition_name: "Duplicate",
    price_guide: [{ finish: "Foil", min_brl: 0.03 }] },
  { edition_code: "ghi", number: "3", edition_name: "Duplicate",
    price_guide: [{ finish: "Foil", min_brl: 0.04 }] },
] } };

test("best edition is a single exact card/finish; ties, unknown codes and duplicates are safe", () => {
  const foil = bestQuoteFromReef(allEditions, { name: "Raio", finish: "foil" });
  assert.deepEqual(foil.edition, { code: "ABC", number: "123", name: "First" });
  assert.equal(foil.priceCents, 300);
  assert.equal(foil.offers, undefined);
  assert.equal(bestQuoteFromReef(allEditions, { name: "Lightning Bolt", finish: "normal" }).priceCents, 750);
  assert.equal(bestQuoteFromReef(allEditions, { name: "Raio X", finish: "foil" }).priceCents, null);
});


const uid = "99999999-9999-4999-8999-999999999999";
const lease = "11111111-1111-4111-8111-111111111111";
const observedAt = "2026-12-20T16:00:00.000Z";
const config = {
  enabled: true, bestEnabled: true, key: "fixture-only",
  supabase: "https://fixture.supabase.co", anon: "fixture", allow: uid, budget: 1,
};
const reply = (body, status = 200) => Response.json(body, { status });
const input = (finish = "foil", extra = {}, allowed = true) => new Request(
  "https://fixture.supabase.co/functions/v1/miaugic-ligamagic-price", {
    method: "POST",
    headers: { Authorization: testBearer(allowed ? uid : "88888888-8888-4888-8888-888888888888") },
    body: JSON.stringify({ mode: "cheapest_edition", name: "Lightning Bolt", finish, ...extra }),
  },
);
function fakeStorage({ mode = "healthy", stale = null } = {}) {
  let fetched = null, pending = false, calls = 0;
  const fetcher = async (url, init) => {
    calls++;
    assert.equal(url.hostname, "fixture.supabase.co");
    assert.equal(init.redirect, "error");
    assert.ok(init.headers.apikey.startsWith("sb_secret_"));
    const data = JSON.parse(init.body);
    assert.match(data.p_card, /^[a-f0-9]{64}$/);
    if (mode === "broken") return reply({ error: "storage" }, 503);
    if (url.pathname.endsWith("miaugic_reef_claim")) {
      if (mode === "cap") return reply({ state: "capped", quote: stale });
      if (fetched) return reply({ state: "hit", quote: fetched });
      if (pending) return reply({ state: "pending", quote: stale });
      pending = true;
      return reply({ state: "claimed", quote: stale, claimToken: lease });
    }
    assert.ok(url.pathname.endsWith("miaugic_reef_finish"));
    assert.equal(data.p_token, lease);
    pending = false;
    if (mode === "fence") return reply(false);
    fetched = data.p_quote === null ? null : { ...data.p_quote, observedAt };
    return reply(true);
  };
  return { fetcher, calls: () => calls };
}
const cacheOf = (storage) => createReefCache({
  url: config.supabase, secret: "sb_secret_fixture_only", fetcher: storage.fetcher,
});
function fakeTransport(onQuote) {
  let calls = 0;
  const http = async (url, params) => {
    calls++;
    if (url.endsWith("/auth/v1/user")) {
      return reply({ id: params.headers.Authorization === testBearer(uid)
        ? uid : "88888888-8888-4888-8888-888888888888" });
    }
    assert.equal(params.headers.Authorization, undefined);
    assert.deepEqual(JSON.parse(params.body), {
      game: "magic", card: "Lightning Bolt", offers_limit: 0,
    });
    return onQuote();
  };
  return { http, calls: () => calls };
}

test("two workers and both finishes share a fenced durable quote", async () => {
  const storage = fakeStorage();
  let upstreamCalls = 0;
  let grant;
  const provider = new Promise((resolve) => { grant = resolve; });
  let reached;
  const started = new Promise((resolve) => { reached = resolve; });
  const transport = fakeTransport(() => {
    upstreamCalls++;
    reached();
    return provider;
  });
  const a = makeHandler({ ...config, reefCache: cacheOf(storage) }, transport.http);
  const b = makeHandler({ ...config, reefCache: cacheOf(storage) }, transport.http);
  const r1 = a(input("both"));
  await started;
  assert.equal((await b(input("normal"))).status, 409);
  grant(reply({
    ...allEditions,
    data: { ...allEditions.data, editions: [
      ...allEditions.data.editions,
      { edition_code: "NOR", number: "11", edition_name: "Other Normal",
        price_guide: [{ finish: "Normal", min_brl: 2 }] },
    ] },
  }));
  const paired = await (await r1).json();
  assert.equal(paired.schema, 3);
  const foil = paired.prices.foil;
  const normal = await (await b(input("normal"))).json();
  assert.deepEqual(paired.prices.normal.edition, normal.edition);
  assert.equal(upstreamCalls, 1);
  assert.deepEqual(foil.edition, { code: "ABC", number: "123", name: "First" });
  assert.equal(foil.priceCents, 300);
  assert.deepEqual(normal.edition, { code: "NOR", number: "11", name: "Other Normal" });
  assert.equal(normal.priceCents, 200);
  assert.equal(normal.observedAt, observedAt);
  assert.equal(paired.observedAt, observedAt);
  assert.equal(paired.stale, false);
});

test("pilot access verifies the account before touching durable storage or ReefAPI", async () => {
  const storage = fakeStorage();
  const transport = fakeTransport(() => assert.fail("must not call ReefAPI"));
  const optIn = makeHandler({ ...config, reefCache: cacheOf(storage) }, transport.http);
  const off = makeHandler({ ...config, enabled: false, reefCache: cacheOf(storage) }, transport.http);
  assert.equal((await off(input("foil", { mode: "pilot_access" }))).status, 503);
  assert.equal(transport.calls(), 0);
  assert.equal((await optIn(input("foil", {}, false))).status, 403);
  const request = () => new Request("https://fixture.supabase.co/prices", {
    method: "POST", headers: { Authorization: testBearer(uid) },
    body: JSON.stringify({ mode: "pilot_access" }),
  });
  assert.deepEqual(await (await optIn(request())).json(), { available: true });
  const unconfigured = makeHandler(config, transport.http);
  assert.deepEqual(await (await unconfigured(request())).json(), { available: false });
  assert.equal((await unconfigured(input())).status, 503);
  assert.equal(storage.calls(), 0);
});

test("hard cap, storage errors and stale fallback cannot bypass the budget", async () => {
  const stale = {
    normal: { priceCents: 100, edition: { code: "OLD", number: "3", name: "Old" } },
    foil: { priceCents: null, edition: null },
    observedAt,
  };
  for (const [mode, old, status] of [["broken", null, 503], ["cap", null, 429], ["cap", stale, 200]]) {
    const storage = fakeStorage({ mode, stale: old });
    const transport = fakeTransport(() => assert.fail("must not call ReefAPI"));
    const handle = makeHandler({ ...config, reefCache: cacheOf(storage) }, transport.http);
    const result = await handle(input("normal"));
    assert.equal(result.status, status);
    if (status === 200) {
      const body = await result.json();
      assert.equal(body.stale, true);
      assert.equal(body.observedAt, observedAt);
      assert.equal(body.priceCents, 100);
    }
  }
  for (const mode of ["healthy", "fence"]) {
    const storage = fakeStorage({ mode, stale });
    const transport = fakeTransport(() => mode === "fence" ? reply(allEditions) : reply({}, 503));
    const handle = makeHandler({ ...config, reefCache: cacheOf(storage) }, transport.http);
    const body = await (await handle(input("normal"))).json();
    assert.equal(body.stale, true);
    assert.equal(body.priceCents, 100);
  }
});

test("diagnostics classify failures without logging card, payload or credential", async () => {
  for (const [expected, answer] of [
    ["http_429", () => reply({ detail: "untrusted detail" }, 429)],
    ["http_5xx", () => reply({}, 503)],
    ["invalid_response", () => reply({ ok: true })],
    ["no_valid_edition", () => reply({ ...allEditions, data: { ...allEditions.data, editions: [] } })],
    ["title_mismatch", () => reply({ ...allEditions, data: { ...allEditions.data, card: { name: "Other" } } })],
    ["timeout", () => { throw new DOMException("untrusted detail", "TimeoutError"); }],
  ]) {
    const storage = fakeStorage();
    let reefCalls = 0;
    const transport = fakeTransport(() => {
      reefCalls++;
      return answer();
    });
    const events = [];
    const handler = makeHandler({
      ...config, reefCache: cacheOf(storage),
      reefDiagnostic: (...fields) => events.push(fields),
    }, transport.http);
    await handler(input("both"));
    assert.deepEqual(events, [["reef_best_quote", expected]]);
    assert.equal(reefCalls, 1);
  }
});

test("one successful guide response after 12 simulated seconds fits the new deadline", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const signals = [];
  t.mock.method(AbortSignal, "timeout", (ms) => {
    const controller = new AbortController();
    signals.push(ms);
    setTimeout(() => controller.abort(new DOMException("Deadline", "TimeoutError")), ms);
    return controller.signal;
  });
  let notifyStarted;
  const started = new Promise((resolve) => { notifyStarted = resolve; });
  let upstreamCalls = 0;
  const storage = fakeStorage();
  const handler = makeHandler({ ...config, reefCache: cacheOf(storage) }, async (url, params) => {
    if (url.endsWith("/auth/v1/user")) return reply({ id: uid });
    upstreamCalls++;
    notifyStarted();
    return new Promise((resolve, reject) => {
      params.signal.addEventListener("abort", () => reject(params.signal.reason), { once: true });
      setTimeout(() => resolve(reply(allEditions)), 12_000);
    });
  });
  const pendingQuote = handler(input("both"));
  await started;
  assert.equal(signals.at(-1), 15_000);
  t.mock.timers.tick(12_000);
  const result = await pendingQuote;
  assert.equal(result.status, 200);
  assert.equal((await result.json()).prices.foil.priceCents, 300);
  assert.equal(upstreamCalls, 1);
});

test("dedicated Viagens OAuth is denied before pricing or quota", async()=>{
  let upstream=0; const handle=makeHandler({enabled:true,key:"fixture-only",supabase:"https://fixture.supabase.co",anon:"fixture",allow:uid,budget:1},async(url)=>{if(url.endsWith("/auth/v1/user"))return Response.json({id:uid});upstream++;throw Error("unexpected provider");});
  const req=new Request("https://fixture.supabase.co/functions/v1/miaugic-ligamagic-price",{method:"POST",headers:{Authorization:testBearer(uid,"3bee197a-a755-40b8-aee8-c755012e040e")},body:JSON.stringify(query)});
  assert.equal((await handle(req)).status,403);assert.equal(upstream,0);
});
