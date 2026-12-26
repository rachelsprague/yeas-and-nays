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

To check the deployed Worker against YouTube itself, open
https://live.yeasandnaysdata.com/ while the channel is streaming: it should
answer `"live": true` within about two minutes (YouTube's page is cached for
60 seconds, and the answer for another 60). The Worker fetches YouTube from
the Cloudflare location nearest the visitor; if YouTube ever answers some
locations (in the EU, for example) with a consent page instead, the Worker
finds no live marker there and answers not live, so the line just doesn't
show for those visitors.
