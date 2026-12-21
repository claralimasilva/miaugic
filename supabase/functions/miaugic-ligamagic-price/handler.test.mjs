import test from "node:test";
import assert from "node:assert/strict";
import { bestQuoteFromReef, makeHandler, quoteFromReef } from "./handler.mjs";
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
    method:"POST", headers: authorized ? {Authorization:"Bearer " + "T".repeat(40)} : {}, body:JSON.stringify(body),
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

test("best mode defaults off; both finishes share one bounded upstream request", async () => {
  const uid = "99999999-9999-4999-8999-999999999999";
  const config = { enabled: true, key:"fixture-only", supabase:"https://fixture.supabase.co", anon:"fixture", allow:uid, budget:1 };
  let used = 0;
  const http = async (url, params) => {
    if (url.endsWith("/auth/v1/user")) return Response.json({ id: uid });
    used++;
    assert.equal(params.headers.Authorization, undefined);
    assert.deepEqual(JSON.parse(params.body), { game:"magic", card:"Lightning Bolt", offers_limit:0 });
    return Response.json(allEditions);
  };
  const input = (finish, extra = {}) => new Request("https://fixture.supabase.co/functions/v1/miaugic-ligamagic-price", {
    method: "POST", headers: { Authorization: "Bearer " + "T".repeat(40) },
    body: JSON.stringify({ mode: "cheapest_edition", name: "Lightning Bolt", finish, ...extra }),
  });
  assert.equal((await makeHandler(config, http)(input("foil"))).status, 503);
  assert.equal(used, 0);
  const handle = makeHandler({ ...config, bestEnabled: true, durableCacheReady: true }, http);
  assert.equal((await handle(input("foil", { edition: "ABC" }))).status, 400);
  const [normal, foil] = await Promise.all([handle(input("normal")), handle(input("foil"))]);
  assert.equal((await normal.json()).priceCents, 750);
  assert.equal((await foil.json()).priceCents, 300);
  assert.equal(used, 1);
});

test("pilot access checks allowlist and configuration without spending a quote", async () => {
  const uid = "99999999-9999-4999-8999-999999999999";
  const config = {
    enabled: true, bestEnabled: true, durableCacheReady: true, key: "fixture-only",
    supabase: "https://fixture.supabase.co", anon: "fixture", allow: uid, budget: 1,
  };
  const input = (token = "T", extra = {}) => new Request(
    "https://fixture.supabase.co/functions/v1/miaugic-ligamagic-price", {
      method: "POST",
      headers: { Authorization: "Bearer " + token.repeat(40) },
      body: JSON.stringify({ mode: "pilot_access", ...extra }),
    },
  );
  const http = async (url, params) => {
    assert.ok(url.endsWith("/auth/v1/user"), "readiness must not call ReefAPI");
    return Response.json({
      id: params.headers.Authorization === "Bearer " + "T".repeat(40)
        ? uid : "88888888-8888-4888-8888-888888888888",
    });
  };
  const cold = makeHandler({ ...config, durableCacheReady: false }, http);
  assert.deepEqual(await (await cold(input())).json(), { available: false });
  const exactRequest = new Request("https://fixture.supabase.co/functions/v1/miaugic-ligamagic-price", {
    method: "POST", headers: { Authorization: "Bearer " + "T".repeat(40) },
    body: JSON.stringify(query),
  });
  assert.equal((await cold(exactRequest)).status, 503);
  const handle = makeHandler(config, http);
  for (let i = 0; i < 8; i++) {
    assert.deepEqual(await (await handle(input())).json(), { available: true });
  }
  assert.equal((await handle(input("D"))).status, 403);
  assert.equal((await handle(input("T", { name: "Raio" }))).status, 400);
  assert.deepEqual(
    await (await makeHandler({ ...config, budget: 0 }, http)(input())).json(),
    { available: false },
  );
  assert.deepEqual(
    await (await makeHandler({ ...config, bestEnabled: false }, http)(input())).json(),
    { available: false },
  );
});
