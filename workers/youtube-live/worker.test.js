// Tests for worker.js: run with `make workertest` (node --test, no dependencies).
// YouTube is never called: each test passes its own fetch.
import test from "node:test";
import assert from "node:assert/strict";
import worker, { liveUrl, status, headers, CHANNEL_LIVE } from "./worker.js";

const ID = "dQw4w9WgXcQ";
const LIVE = `<html><head><link rel="canonical" href="https://www.youtube.com/watch?v=${ID}"></head>
  <script>var x = {"isLiveNow":true};</script></html>`;
const OFFLINE = `<html><head><link rel="canonical" href="https://www.youtube.com/channel/UChQadJSloChoz_O-Ak1kzmg"></head></html>`;
const UPCOMING = `<html><head><link rel="canonical" href="https://www.youtube.com/watch?v=${ID}"></head>
  <script>var x = {"isUpcoming":true, "isLiveNow":false};</script></html>`;
const ENDED = `<html><head><link rel="canonical" href="https://www.youtube.com/watch?v=${ID}"></head>
  <script>var x = {"isLiveContent":true, "isLiveNow":false};</script></html>`;
// Live, with an upcoming stream elsewhere on the page (a suggested video).
const LIVE_WITH_UPCOMING = LIVE.replace("</script>", "</script><script>var y = {\"isUpcoming\":true};</script>");

const serve = (body, init = { status: 200 }) => {
  const calls = [];
  const fetchImpl = async (url, opts) => {
    calls.push({ url, opts });
    return new Response(body, init);
  };
  return { fetchImpl, calls };
};

const get = (origin, method = "GET") =>
  new Request("https://example.workers.dev/", { method, headers: origin ? { Origin: origin } : {} });

test("a /watch canonical link is live", () => {
  assert.equal(liveUrl(LIVE), `https://www.youtube.com/watch?v=${ID}`);
});

test("the channel's own canonical link is not live", () => {
  assert.equal(liveUrl(OFFLINE), null);
});

test("a scheduled stream that hasn't started is not live", () => {
  assert.equal(liveUrl(UPCOMING), null);
});

test("a stream that has ended is not live", () => {
  assert.equal(liveUrl(ENDED), null);
});

test("an upcoming stream elsewhere on a live page doesn't hide it", () => {
  assert.equal(liveUrl(LIVE_WITH_UPCOMING), `https://www.youtube.com/watch?v=${ID}`);
});

test("a page without a canonical link is not live", () => {
  assert.equal(liveUrl("<html>consent</html>"), null);
});

test("a malformed video ID is not live", () => {
  assert.equal(liveUrl(`<link rel="canonical" href="https://www.youtube.com/watch?v=abc&quot;x">`), null);
});

test("status reads the channel's /live page, cached at the edge", async () => {
  const { fetchImpl, calls } = serve(LIVE);
  assert.deepEqual(await status(fetchImpl), { live: true, url: `https://www.youtube.com/watch?v=${ID}` });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, CHANNEL_LIVE);
  assert.deepEqual(calls[0].opts.cf, { cacheTtl: 60, cacheEverything: true });
});

test("status is not live when YouTube errors or the fetch throws", async () => {
  assert.deepEqual(await status(serve(LIVE, { status: 503 }).fetchImpl), { live: false });
  assert.deepEqual(await status(async () => { throw new Error("network"); }), { live: false });
});

test("the site's origins get a CORS header; others don't", () => {
  assert.equal(headers("https://yeasandnaysdata.com")["Access-Control-Allow-Origin"], "https://yeasandnaysdata.com");
  assert.equal(headers("https://example.com")["Access-Control-Allow-Origin"], undefined);
  assert.equal(headers(null)["Access-Control-Allow-Origin"], undefined);
});

test("GET answers JSON with a one-minute cache", async () => {
  const res = await worker.fetch(get("https://yeasandnaysdata.com"), {}, {}, serve(OFFLINE).fetchImpl);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("Cache-Control"), "public, max-age=60");
  assert.equal(res.headers.get("Vary"), "Origin");
  assert.match(res.headers.get("Content-Type"), /^application\/json/);
  assert.deepEqual(await res.json(), { live: false });
});

test("HEAD has no body; other methods are refused", async () => {
  const head = await worker.fetch(get(null, "HEAD"), {}, {}, serve(LIVE).fetchImpl);
  assert.equal(head.status, 200);
  assert.equal(await head.text(), "");
  const post = await worker.fetch(get(null, "POST"), {}, {}, serve(LIVE).fetchImpl);
  assert.equal(post.status, 405);
  assert.equal(post.headers.get("Allow"), "GET, HEAD");
});
