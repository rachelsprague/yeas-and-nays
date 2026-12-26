// Says whether the Yeas & Nays YouTube channel is streaming live, for the
// site's "Live on YouTube" line (site/assets/js/youtube-live.js). The site is
// on GitHub Pages, which runs no server code, and a browser can't read
// youtube.com itself (CORS), so this Cloudflare Worker reads it instead.
//
// It reads the channel's public /live page: while a stream is live, that
// page's canonical link is the stream's /watch?v= address; otherwise it is
// the channel. No API key and no quota (the YouTube Data API's search would
// use up its daily quota quickly when every open page checks each minute).
// A scheduled stream that hasn't started, or one that just ended, can also
// have a /watch link, so the page must also mark the stream "isLiveNow":true
// (once, in the video's own details). YouTube's page is cached at the
// edge for 60 seconds, so open pages share one fetch a minute per location.
// Any failure answers "not live": the site then shows nothing.
//
// Response: {"live": true, "url": "https://www.youtube.com/watch?v=..."} or
// {"live": false}. Stateless: no storage, no visitor data kept.

export const CHANNEL_LIVE = "https://www.youtube.com/@yeasandnaysdata/live";
export const CACHE_SECONDS = 60;
export const ALLOWED_ORIGINS = [
  "https://yeasandnaysdata.com",
  "https://www.yeasandnaysdata.com",
  "http://localhost:4000",
  "http://127.0.0.1:4000",
];

const CANONICAL = /<link\s+rel="canonical"\s+href="https:\/\/www\.youtube\.com\/watch\?v=([A-Za-z0-9_-]{11})"/;
const LIVE_NOW = /"isLiveNow"\s*:\s*true/;

// The live stream's address from the /live page's HTML, or null.
export function liveUrl(html) {
  const m = CANONICAL.exec(html);
  if (!m || !LIVE_NOW.test(html)) return null;
  return `https://www.youtube.com/watch?v=${m[1]}`;
}

export async function status(fetchImpl = fetch) {
  try {
    const res = await fetchImpl(CHANNEL_LIVE, {
      headers: { "Accept-Language": "en-US,en;q=0.9", "User-Agent": "Mozilla/5.0" },
      cf: { cacheTtl: CACHE_SECONDS, cacheEverything: true },
    });
    if (!res.ok) return { live: false };
    const url = liveUrl(await res.text());
    return url ? { live: true, url } : { live: false };
  } catch {
    return { live: false };
  }
}

export function headers(origin) {
  const h = {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": `public, max-age=${CACHE_SECONDS}`,
    "X-Content-Type-Options": "nosniff",
    Vary: "Origin",
  };
  if (ALLOWED_ORIGINS.includes(origin)) h["Access-Control-Allow-Origin"] = origin;
  return h;
}

export default {
  async fetch(request, env, ctx, fetchImpl = fetch) {
    const h = headers(request.headers.get("Origin"));
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response(null, { status: 405, headers: { ...h, Allow: "GET, HEAD" } });
    }
    const body = JSON.stringify(await status(fetchImpl));
    return new Response(request.method === "HEAD" ? null : body, { headers: h });
  },
};
