# youtube-live

A Cloudflare Worker that answers whether the Yeas & Nays YouTube channel is
streaming live: `{"live": true, "url": "https://www.youtube.com/watch?v=..."}`
or `{"live": false}`. The site's `assets/js/youtube-live.js` asks it once a
minute, while the tab is visible, and shows a "Live on YouTube" line on the
home page and /keep-up/ when it says live. See the comment in `worker.js` for
how it decides.

The site is on GitHub Pages, which runs no server code, and a browser can't
read youtube.com directly, so this small endpoint does it. It keeps no state
and no visitor data.

## Deploy

Deployed by hand, not by a workflow:

```
cd workers/youtube-live
npx wrangler deploy
```

It is served at https://live.yeasandnaysdata.com/ (a custom domain on the
site's Cloudflare zone, set in `wrangler.toml`), which `youtube_live_status`
in `site/_config.yml` names. With that setting empty, the site never calls
the Worker and shows no live line.

## Test

`make workertest` (Node, no dependencies; YouTube is never called).
