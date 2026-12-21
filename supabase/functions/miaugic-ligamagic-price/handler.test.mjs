import test from "node:test";
import assert from "node:assert/strict";
import { makeHandler, quoteFromReef } from "./handler.mjs";
const query = { name: "Lightning Bolt", edition: "M10", collectorNumber: "146", finish: "foil" };
// Synthetic candidate shape; never used as live evidence.
const sample = { ok: true, data: { printings: [
  { edition_code: "M10", collector_number: "146", price_guide: [{ finish: "Normal", price_min_brl: 1.01 }, { finish: "Foil", price_min_brl: 23.45 }] },
  { edition_code: "XYZ", collector_number: "146", price_guide: [{ finish: "Foil", price_min_brl: 1 }] },
] } };
test("exact collector number, set and finish only", () => {
  assert.equal(quoteFromReef(sample, query).priceCents, 2345);
  assert.equal(quoteFromReef(sample, { ...query, finish: "normal" }).priceCents, 101);
  assert.equal(quoteFromReef(sample, { ...query, collectorNumber: "0146" }).priceCents, null);
  assert.equal(quoteFromReef(sample, { ...query, edition: "QQQ" }).priceCents, null);
  assert.equal(quoteFromReef({ ...sample, data: { printings: [...sample.data.printings, sample.data.printings[0]] } }, query).priceCents, null);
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
  assert.equal((await reply.json()).priceCents, 2345);
  assert.equal((await handle(input(query))).status, 200);
  assert.equal((await handle(input({ ...query, finish:"normal" }))).status, 429);
  assert.equal(used, 1);
});
