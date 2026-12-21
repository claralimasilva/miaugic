// Server-only adapter: callers must first verify identity and the pilot allowlist.
// It exposes neither a route nor a client-storage mechanism.
const states = new Set(["hit", "pending", "capped", "claimed"]);
const keyPattern = /^[a-f0-9]{64}$/;
const uuidPattern = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const codePattern = /^[A-Za-z0-9]{1,12}$/;
const numberPattern = /^[A-Za-z0-9*+._/-]{1,20}$/;
const error = () => new Error("Reef cache unavailable");

function safeSide(side) {
  if (!side || typeof side !== "object") throw error();
  const { priceCents, edition } = side;
  if (priceCents === null && edition === null) return { priceCents, edition };
  if (!Number.isInteger(priceCents) || priceCents < 0 || priceCents > 100000000 ||
      !edition || typeof edition.code !== "string" || !codePattern.test(edition.code) ||
      typeof edition.number !== "string" || !numberPattern.test(edition.number) ||
      typeof edition.name !== "string" || edition.name.trim() === "" ||
      edition.name.length > 120 || /[\x00-\x1f\x7f-\x9f]/u.test(edition.name)) {
    throw error();
  }
  return {
    priceCents,
    edition: { code: edition.code, number: edition.number, name: edition.name },
  };
}

function safePair(pair) {
  if (!pair || typeof pair !== "object") throw error();
  const normal = safeSide(pair.normal);
  const foil = safeSide(pair.foil);
  if (normal.priceCents === null && foil.priceCents === null) throw error();
  return { normal, foil };
}

async function readSmallJson(response) {
  const reader = response.body?.getReader();
  if (!reader) throw error();
  const buffer = new Uint8Array(8192);
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (size + value.byteLength > buffer.byteLength) throw error();
      buffer.set(value, size);
      size += value.byteLength;
    }
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(buffer.subarray(0, size)));
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

export function createReefCache({ url, secret, fetcher = globalThis.fetch }) {
  const server = new URL(url);
  if (server.protocol !== "https:" || server.username || server.password ||
      server.pathname !== "/" || server.search || server.hash ||
      typeof secret !== "string" || !/^(sb_secret_|eyJ)/.test(secret)) {
    throw error();
  }
  const headers = { "content-type": "application/json", apikey: secret };
  if (!secret.startsWith("sb_secret_")) headers.authorization = `Bearer ${secret}`;

  async function rpc(name, body) {
    if (typeof body.p_card !== "string" || !keyPattern.test(body.p_card)) throw error();
    try {
      const response = await fetcher(new URL(`/rest/v1/rpc/${name}`, server), {
        method: "POST",
        headers,
        body: JSON.stringify(body),
        redirect: "error",
        signal: AbortSignal.timeout(3000),
      });
      if (!response.ok) throw error();
      return await readSmallJson(response);
    } catch (_) {
      // No retries; a timed-out reservation may already have been charged.
      throw error();
    }
  }

  return {
    async claim(cardKey) {
      const result = await rpc("miaugic_reef_claim", { p_card: cardKey });
      if (!result || !states.has(result.state)) throw error();
      let quote = null;
      if (result.quote !== null) {
        const pair = safePair(result.quote);
        const observedAt = result.quote?.observedAt;
        if (typeof observedAt !== "string" || observedAt.length > 50 ||
            !Number.isFinite(Date.parse(observedAt))) throw error();
        quote = { ...pair, observedAt };
      }
      if (result.state === "hit" && quote === null) throw error();
      if (result.state === "claimed") {
        if (typeof result.claimToken !== "string" || !uuidPattern.test(result.claimToken)) {
          throw error();
        }
        return { state: result.state, quote, claimToken: result.claimToken };
      }
      return { state: result.state, quote };
    },
    async finish(cardKey, claimToken, quote) {
      if (typeof claimToken !== "string" || !uuidPattern.test(claimToken)) throw error();
      const result = await rpc("miaugic_reef_finish", {
        p_card: cardKey,
        p_token: claimToken,
        p_quote: quote === null ? null : safePair(quote),
      });
      if (typeof result !== "boolean") throw error();
      return result;
    },
  };
}
