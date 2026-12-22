"""Render an explainer video for the YouTube channel from a script in brand/video/.

Each script (brand/video/<name>.yml) lists text slides. Definition slides name
an entry in site/_data/procedures.yml instead of carrying their own text, so
the video always uses the site's wording (STYLE.md: the same words every
time). Slides are drawn in the trailer's look (aubergine and paper, Newsreader
and IBM Plex Sans) and joined into a 1920x1080 MP4 with ffmpeg, with hard cuts
and no sound.

    uv run python scripts/explainer_video.py cloture

Writes build/video/<name>/ (gitignored): the slides as PNGs, <name>.mp4,
<name>.srt (captions with the slide text, to upload with the video) and
<name>-youtube.txt (title, category and description to paste into YouTube
Studio). Needs ffmpeg on the PATH; --no-video stops after the slides,
captions and description.
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import yaml
from PIL import Image, ImageDraw

from yan.cards import sans, serif
from yan.config import REPO_ROOT

SCRIPTS = REPO_ROOT / "brand" / "video"
PROCEDURES = REPO_ROOT / "site" / "_data" / "procedures.yml"
OUT = REPO_ROOT / "build" / "video"
# brand/svg/lockup-dark.svg as a PNG, since Pillow can't read SVG. Remake it
# after changing the SVG: rsvg-convert -w 1200 brand/svg/lockup-dark.svg -o brand/video/lockup-dark-1200.png
LOCKUP = REPO_ROOT / "brand" / "video" / "lockup-dark-1200.png"

WIDTH, HEIGHT = 1920, 1080
MARGIN = 160
TEXT_WIDTH = WIDTH - 2 * MARGIN
AUBERGINE, PAPER = "#5A3463", "#F2EFE6"
FPS = 30

# Reading time: about 150 words a minute, plus a moment to take in the slide.
WORDS_PER_SECOND = 2.5
SETTLE_SECONDS = 2.0
MIN_SECONDS = 4.0

BODY_SIZES = (76, 68, 60)  # largest that fits wins
BODY_LINES = 7
HEADING_SIZE = 48
FOOTER = "yeasandnaysdata.com"

KINDS = {"title", "text", "sources", "end"}


@dataclass(frozen=True)
class Slide:
    kind: str
    heading: str | None
    body: str | None  # text and title slides' main text
    lines: tuple[str, ...]  # sources slide
    note: str | None  # title and end slides' small line
    seconds: float


# Script -> slides

def sentences(text: str) -> list[str]:
    """Split a definition into sentences: a period, then a space and a capital letter."""
    return re.split(r"(?<=\.)\s+(?=[A-Z])", " ".join(text.split()))


def procedure_entries(procedures: dict) -> dict[str, dict]:
    """Every entry in procedures.yml by key, from all of its lists."""
    entries = {}
    for items in procedures.values():
        for item in items or []:
            if item["key"] in entries:
                raise ValueError(f"procedures.yml has two entries with key {item['key']!r}")
            entries[item["key"]] = item
    return entries


def resolve(ref: dict, entries: dict[str, dict]) -> str:
    """The text a `from` block names, word for word from procedures.yml."""
    key, field = ref["key"], ref["field"]
    if key not in entries:
        raise ValueError(f"procedures.yml has no entry {key!r}")
    if field not in entries[key]:
        raise ValueError(f"procedures.yml entry {key!r} has no field {field!r}")
    parts = sentences(entries[key][field])
    picked = ref.get("sentences", range(len(parts)))
    for i in picked:
        if not 0 <= i < len(parts):
            raise ValueError(f"{key}.{field} has {len(parts)} sentences; no sentence {i}")
    return " ".join(parts[i] for i in picked)


def reading_seconds(*texts: str | None) -> float:
    words = sum(len(t.split()) for t in texts if t)
    return max(MIN_SECONDS, round(SETTLE_SECONDS + words / WORDS_PER_SECOND, 1))


def load_slides(script: dict, procedures: dict) -> list[Slide]:
    entries = procedure_entries(procedures)
    slides = []
    for n, raw in enumerate(script["slides"], 1):
        kind = raw.get("kind")
        if kind not in KINDS:
            raise ValueError(f"slide {n}: kind must be one of {sorted(KINDS)}, not {kind!r}")
        if "from" in raw and "body" in raw:
            raise ValueError(f"slide {n}: give `from` or `body`, not both")
        if kind != "text" and ("from" in raw or "body" in raw):
            raise ValueError(f"slide {n}: only a text slide takes `from` or `body`")
        if kind == "text" and "from" not in raw and "body" not in raw:
            raise ValueError(f"slide {n}: a text slide needs `from` or `body`")
        body = resolve(raw["from"], entries) if "from" in raw else raw.get("body")
        lines = tuple(raw.get("lines", ()))
        heading, note = raw.get("heading"), raw.get("note")
        minimum = reading_seconds(heading, body, note, *lines)
        seconds = raw.get("seconds", minimum)
        if seconds < minimum:
            raise ValueError(f"slide {n}: {seconds} s is too short to read; at least {minimum} s")
        slides.append(Slide(kind, heading, body, lines, note, float(seconds)))
    return slides


# Drawing

def wrap(draw: ImageDraw.ImageDraw, text: str, font, width: int) -> list[str]:
    """Greedy word wrap; raises if a single word is wider than the line."""
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=font) <= width:
            line = trial
            continue
        if not line:
            raise ValueError(f"{word!r} is wider than the slide")
        lines.append(line)
        line = word
        if draw.textlength(line, font=font) > width:
            raise ValueError(f"{word!r} is wider than the slide")
    if line:
        lines.append(line)
    return lines


def fit_body(draw: ImageDraw.ImageDraw, text: str) -> tuple[object, list[str]]:
    """The largest body size whose wrapped text fits in BODY_LINES lines."""
    for size in BODY_SIZES:
        font = serif(size, 500)
        lines = wrap(draw, text, font, TEXT_WIDTH)
        if len(lines) <= BODY_LINES:
            return font, lines
    raise ValueError(f"text doesn't fit on one slide; split it: {text[:60]}…")


def draw_centered(draw, y: int, text: str, font) -> None:
    draw.text((WIDTH // 2, y), text, font=font, fill=PAPER, anchor="mm")


def draw_slide(slide: Slide) -> Image.Image:
    img = Image.new("RGB", (WIDTH, HEIGHT), AUBERGINE)
    d = ImageDraw.Draw(img)

    if slide.kind == "title":
        draw_centered(d, HEIGHT // 2 - 50, slide.heading, serif(124, 600))
        if slide.note:
            draw_centered(d, HEIGHT // 2 + 90, slide.note, sans(56, 500))
    elif slide.kind == "end":
        # The trailer's end card: the lockup, then the note (the site's URL).
        lockup = Image.open(LOCKUP).convert("RGBA")
        img.paste(lockup, ((WIDTH - lockup.width) // 2, HEIGHT // 2 - 60 - lockup.height // 2), lockup)
        if slide.note:
            draw_centered(d, HEIGHT // 2 + 150, slide.note, sans(56, 500))
    else:
        heading_font = sans(HEADING_SIZE, 500)
        if slide.kind == "text":
            font, lines = fit_body(d, slide.body)
            leading = round(font.size * 1.3)
        else:  # sources
            font = sans(52, 400)
            lines = [part for line in slide.lines for part in wrap(d, line, font, TEXT_WIDTH)]
            leading = round(font.size * 1.6)
        # Heading, a rule, then the body, centered as one block.
        block = HEADING_SIZE + 40 + 60 + leading * len(lines)
        y = (HEIGHT - block) // 2
        if slide.heading:
            d.text((MARGIN, y), slide.heading, font=heading_font, fill=PAPER, anchor="lt")
        y += HEADING_SIZE + 40
        d.line([(MARGIN, y), (MARGIN + 120, y)], fill=PAPER, width=4)
        y += 60
        for line in lines:
            d.text((MARGIN, y), line, font=font, fill=PAPER, anchor="lt")
            y += leading
        d.text((MARGIN, HEIGHT - 80), FOOTER, font=sans(32, 500), fill=PAPER, anchor="ls")
    return img


# Captions and video

def timestamp(seconds: float) -> str:
    ms = round(seconds * 1000)
    h, ms = divmod(ms, 3_600_000)
    m, ms = divmod(ms, 60_000)
    s, ms = divmod(ms, 1000)
    return f"{h:02}:{m:02}:{s:02},{ms:03}"


def caption_text(slide: Slide) -> str:
    if slide.kind == "title":
        return "\n".join(t for t in (slide.heading, slide.note) if t)
    if slide.kind == "end":
        return "\n".join(t for t in ("Yeas & Nays", slide.note) if t)
    if slide.kind == "sources":
        return "\n".join((slide.heading or "", *slide.lines)).strip()
    return f"{slide.heading}: {slide.body}" if slide.heading else slide.body


def srt(slides: list[Slide]) -> str:
    blocks, start = [], 0.0
    for n, slide in enumerate(slides, 1):
        end = start + slide.seconds
        blocks.append(f"{n}\n{timestamp(start)} --> {timestamp(end)}\n{caption_text(slide)}\n")
        start = end
    return "\n".join(blocks)


def concat_list(pngs: list[Path], slides: list[Slide]) -> str:
    """ffmpeg concat-demuxer input: each image and how long it shows."""
    lines = []
    for png, slide in zip(pngs, slides, strict=True):
        lines += [f"file '{png.name}'", f"duration {slide.seconds}"]
    lines.append(f"file '{pngs[-1].name}'")  # the demuxer needs the last file again for its duration to count
    return "\n".join(lines) + "\n"


def youtube_text(script: dict, slides: list[Slide]) -> str:
    yt = script["youtube"]
    minutes, seconds = divmod(round(sum(s.seconds for s in slides)), 60)
    return (f"Title: {yt['title']}\nCategory: {yt['category']}\nLength: {minutes}:{seconds:02}\n\n"
            f"{yt['description'].strip()}\n")


def render(name: str, video: bool = True, scripts: Path = SCRIPTS, out_root: Path = OUT) -> Path:
    if not re.fullmatch(r"[a-z0-9_-]+", name):
        raise ValueError(f"script name must be lowercase letters, digits, - or _, not {name!r}")
    script = yaml.safe_load((scripts / f"{name}.yml").read_text())
    slides = load_slides(script, yaml.safe_load(PROCEDURES.read_text()))
    out = out_root / name
    out.mkdir(parents=True, exist_ok=True)

    pngs = []
    for n, slide in enumerate(slides, 1):
        png = out / f"slide{n:02}.png"
        draw_slide(slide).save(png)
        pngs.append(png)
    (out / f"{name}.srt").write_text(srt(slides))
    (out / f"{name}-youtube.txt").write_text(youtube_text(script, slides))
    if not video:
        return out

    if not shutil.which("ffmpeg"):
        sys.exit("ffmpeg not found; install it or pass --no-video")
    (out / "slides.txt").write_text(concat_list(pngs, slides))
    mp4 = out / f"{name}.mp4"
    total = sum(s.seconds for s in slides)
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", "slides.txt",
         "-vf", f"fps={FPS},format=yuv420p", "-c:v", "libx264", "-tune", "stillimage", "-crf", "18",
         "-t", str(total),  # the repeated last file would otherwise show for an extra slide's length
         "-movflags", "+faststart", mp4.name],
        cwd=out, check=True,
    )
    return mp4


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("name", help="script name in brand/video/, without .yml (e.g. cloture)")
    parser.add_argument("--no-video", action="store_true", help="write slides, captions and description only")
    args = parser.parse_args(argv)
    print(render(args.name, video=not args.no_video))


if __name__ == "__main__":
    main()
