import importlib.util
import sys
from pathlib import Path

import pytest
import yaml
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "explainer_video.py"
spec = importlib.util.spec_from_file_location("explainer_video", SCRIPT)
ev = importlib.util.module_from_spec(spec)
sys.modules["explainer_video"] = ev  # dataclasses look the module up while it loads
spec.loader.exec_module(ev)

PROCEDURES = yaml.safe_load((ROOT / "site" / "_data" / "procedures.yml").read_text())
VIDEO_SCRIPTS = sorted((ROOT / "brand" / "video").glob("*.yml"))

FAKE = {
    "questions": [{"key": "cloture", "definition": "First one. Second (60); third part. Third one."}],
    "terms": [{"key": "filibuster", "definition": "Only one."}],
}


# sentences / resolve

def test_sentences_splits_on_a_period_before_a_capital():
    assert ev.sentences("A vote. On most (60); on others. Invoking it.") == [
        "A vote.", "On most (60); on others.", "Invoking it."]


def test_sentences_joins_folded_lines():
    assert ev.sentences("A vote\n  to limit. Then") == ["A vote to limit.", "Then"]


def test_resolve_picks_sentences_from_any_list():
    entries = ev.procedure_entries(FAKE)
    assert ev.resolve({"key": "cloture", "field": "definition", "sentences": [0, 2]}, entries) == "First one. Third one."
    assert ev.resolve({"key": "filibuster", "field": "definition"}, entries) == "Only one."


@pytest.mark.parametrize("ref, message", [
    ({"key": "nope", "field": "definition"}, "no entry 'nope'"),
    ({"key": "cloture", "field": "timing"}, "no field 'timing'"),
    ({"key": "cloture", "field": "definition", "sentences": [3]}, "no sentence 3"),
    ({"key": "cloture", "field": "definition", "sentences": [-1]}, "no sentence -1"),
])
def test_resolve_rejects_what_procedures_yml_lacks(ref, message):
    with pytest.raises(ValueError, match=message):
        ev.resolve(ref, ev.procedure_entries(FAKE))


# load_slides

def test_reading_time_counts_every_word():
    assert ev.reading_seconds("one two") == ev.MIN_SECONDS
    assert ev.reading_seconds(" ".join(["w"] * 25), " ".join(["w"] * 25)) == 22.0  # 2 s + 50 words at 2.5 a second


def test_load_slides_rejects_a_slide_too_short_to_read():
    script = {"slides": [{"kind": "text", "heading": "H", "body": " ".join(["w"] * 30), "seconds": 5}]}
    with pytest.raises(ValueError, match="too short to read"):
        ev.load_slides(script, FAKE)


def test_load_slides_rejects_body_and_from_together():
    script = {"slides": [{"kind": "text", "body": "x", "from": {"key": "filibuster", "field": "definition"}}]}
    with pytest.raises(ValueError, match="not both"):
        ev.load_slides(script, FAKE)


def test_load_slides_rejects_an_unknown_kind():
    with pytest.raises(ValueError, match="kind must be"):
        ev.load_slides({"slides": [{"kind": "chart"}]}, FAKE)


# The committed scripts

@pytest.mark.parametrize("path", VIDEO_SCRIPTS, ids=lambda p: p.stem)
def test_committed_script_definitions_are_procedures_yml_word_for_word(path):
    script = yaml.safe_load(path.read_text())
    entries = ev.procedure_entries(PROCEDURES)
    slides = ev.load_slides(script, PROCEDURES)
    for raw, slide in zip(script["slides"], slides, strict=True):
        if "from" in raw:
            source = " ".join(entries[raw["from"]["key"]][raw["from"]["field"]].split())
            assert slide.body in source
        else:
            # Only titles, headings and sources are typed in the script: no definitions.
            assert raw["kind"] != "text" or "body" not in raw


@pytest.mark.parametrize("path", VIDEO_SCRIPTS, ids=lambda p: p.stem)
def test_committed_script_slides_fit_and_upload_text_is_complete(path):
    script = yaml.safe_load(path.read_text())
    slides = ev.load_slides(script, PROCEDURES)
    for slide in slides:
        assert ev.draw_slide(slide).size == (ev.WIDTH, ev.HEIGHT)  # raises if text doesn't fit
    assert script["youtube"]["category"] == "Education"
    assert script["youtube"]["title"] and script["youtube"]["description"]


# Drawing

def test_fit_body_rejects_text_too_long_for_one_slide():
    d = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    with pytest.raises(ValueError, match="split it"):
        ev.fit_body(d, " ".join(["procedure"] * 200))


def test_wrap_rejects_a_word_wider_than_the_line():
    d = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    with pytest.raises(ValueError, match="wider than the slide"):
        ev.wrap(d, "a " + "x" * 400, ev.serif(76, 500), ev.TEXT_WIDTH)


# Captions and ffmpeg input

def slide(seconds, body="Body.", kind="text", heading="Heading"):
    return ev.Slide(kind, heading, body, (), None, seconds)


def test_timestamp_formats_hours_minutes_seconds_and_ms():
    assert ev.timestamp(0) == "00:00:00,000"
    assert ev.timestamp(79.6) == "00:01:19,600"
    assert ev.timestamp(3725.25) == "01:02:05,250"


def test_srt_times_follow_each_slide():
    out = ev.srt([slide(4.8, kind="title", body=None), slide(16.0)])
    assert out == ("1\n00:00:00,000 --> 00:00:04,800\nHeading\n\n"
                   "2\n00:00:04,800 --> 00:00:20,800\nHeading: Body.\n")


def test_concat_list_repeats_the_last_image():
    pngs = [Path("slide01.png"), Path("slide02.png")]
    assert ev.concat_list(pngs, [slide(4.0), slide(6.5)]) == (
        "file 'slide01.png'\nduration 4.0\nfile 'slide02.png'\nduration 6.5\nfile 'slide02.png'\n")
