import test from "node:test";
import assert from "node:assert/strict";
import { createReefCache } from "./reef_cache.mjs";

const url = "https://project.example.test";
const secret = "sb_secret_test_only";
const key = "a".repeat(64);
const claimToken = "12345678-1234-1234-1234-123456789012";
const observedAt = "2026-12-20T12:00:00Z";
const normal = { priceCents: 100, edition: { code: "TST", number: "11", name: "Edição normal" } };
const foil = { priceCents: 240, edition: { code: "FOIL", number: "22", name: "Edição metalizada" } };

test("keeps two independently selected editions and strips all other fields", async () => {
  const requested = [];
  const cache = createReefCache({
    url, secret, fetcher: async (uri, init) => {
      requested.push(JSON.parse(init.body));
      assert.equal(uri.origin, url);
      assert.equal(init.headers.apikey, secret);
      assert.equal(init.headers.authorization, undefined);
      assert.equal(init.redirect, "error");
      if (uri.pathname.endsWith("/miaugic_reef_claim")) {
        return Response.json({ state: "claimed", claimToken, quote: { normal, foil, observedAt, seller: "unused" } });
      }
      return Response.json(true);
    },
  });
  assert.deepEqual(await cache.claim(key), { state: "claimed", claimToken, quote: { normal, foil, observedAt } });
  assert.equal(await cache.finish(key, claimToken, { normal, foil, observedAt, seller: "unused" }), true);
  assert.deepEqual(requested[1].p_quote, { normal, foil });
  await cache.finish(key, claimToken, null);
  assert.equal(requested[2].p_quote, null);
});

test("invalid key, malformed storage responses and failed requests fail closed without retries", async () => {
  let requests = 0;
  const cache = createReefCache({
    url, secret, fetcher: async () => {
      requests++;
      return Response.json({ state: "claimed", claimToken: "bad", quote: null });
    },
  });
  await assert.rejects(cache.claim("different card"));
  assert.equal(requests, 0);
  await assert.rejects(cache.claim(key));
  assert.equal(requests, 1);
  const failed = createReefCache({
    url, secret, fetcher: async () => {
      requests++;
      throw new Error("sensitive response");
    },
  });
  await assert.rejects(failed.claim(key), /Reef cache unavailable/);
  assert.equal(requests, 2);
});
