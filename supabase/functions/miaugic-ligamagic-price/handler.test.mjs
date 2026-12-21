import test from "node:test";
import assert from "node:assert/strict";
import { makeHandler, quoteFromReef } from "./handler.mjs";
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
