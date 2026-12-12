# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow>=11", "playwright>=1.48"]
# ///
"""Take a screenshot of each status board screen for the /keep-up/ page.

Serves the built site (site/_site/, from `make site`) on a local port, opens
/board/?screen=<name> for each screen in a headless Chromium at a 16:9 TV
size, and writes site/assets/img/board/<name>.webp (light) and <name>-dark.webp, plus the date taken to
site/_data/board_screenshots.yml for the page's caption.

    make site
    uv run scripts/board_screenshots.py

The first run may need the browser: `uv run --with playwright playwright
install chromium`. Run it again when a board screen changes; the pictures show
the votes on file the day they're taken, and the caption says so.
"""

from __future__ import annotations

import datetime as dt
import functools
import http.server
import io
import sys
import threading
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site" / "_site"
OUT = ROOT / "site" / "assets" / "img" / "board"
DATA = ROOT / "site" / "_data" / "board_screenshots.yml"

# The board's screens, in its own order (site/board/index.html).
SCREENS = ["today", "votes", "floor", "hearings", "court", "week", "recent", "house", "senate"]
# Each screen is taken in both themes: <name>.webp for light, <name>-dark.webp
# for dark (the /keep-up/ page shows the one that matches the reader's browser).
THEMES = [("light", ""), ("dark", "-dark")]
# Rendered at a TV's shape, then scaled down so each file stays small.
VIEWPORT = {"width": 1600, "height": 900}
WIDTH = 1200


class _Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def serve(directory: Path) -> http.server.ThreadingHTTPServer:
    handler = functools.partial(_Quiet, directory=str(directory))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def shrink(png: bytes) -> bytes:
    image = Image.open(io.BytesIO(png)).convert("RGB")
    image = image.resize((WIDTH, round(image.height * WIDTH / image.width)), Image.LANCZOS)
    out = io.BytesIO()
    image.save(out, "WEBP", quality=82, method=6)
    return out.getvalue()


def main() -> int:
    if not (SITE / "board" / "index.html").exists():
        print("No built board at site/_site/board/. Run `make site` first.", file=sys.stderr)
        return 1
    OUT.mkdir(parents=True, exist_ok=True)
    server = serve(SITE)
    base = f"http://127.0.0.1:{server.server_address[1]}"
    try:
        with sync_playwright() as p:
            browser = p.chromium.launch()
            # Each theme in turn, with reduced motion so no cross-fade or
            # burn-in shift is caught mid-way.
            for scheme, suffix in THEMES:
                page = browser.new_page(viewport=VIEWPORT, color_scheme=scheme, reduced_motion="reduce")
                for name in SCREENS:
                    page.goto(f"{base}/board/?screen={name}", wait_until="networkidle")
                    # Some screens show only when there's something for them (hearings,
                    # Supreme Court arguments, the day's vote breakdowns): keep the
                    # picture already on file rather than wait for one that isn't there.
                    if not page.locator(f'[data-screen="{name}"]').count():
                        print(f"{name}{suffix}: not on the board today; picture left as it was")
                        continue
                    page.wait_for_selector(f'[data-screen="{name}"].is-current')
                    # A breakdown screen's map is drawn once its shapes load (vote-map.js).
                    if page.locator(f'[data-screen="{name}"] [data-vmap]').count():
                        page.wait_for_selector(f'[data-screen="{name}"] [data-vmap].ready')
                    page.evaluate("document.fonts.ready")
                    path = OUT / f"{name}{suffix}.webp"
                    path.write_bytes(shrink(page.screenshot()))
                    print(f"{path.relative_to(ROOT)}: {path.stat().st_size // 1024} KB")
                page.close()
            browser.close()
    finally:
        server.shutdown()
    taken = dt.date.today().isoformat()
    DATA.write_text(
        "# Written by scripts/board_screenshots.py: the day the /keep-up/ board\n"
        "# screenshots were taken, for their caption.\n"
        f"taken: {taken}\n"
    )
    print(f"{DATA.relative_to(ROOT)}: taken {taken}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
