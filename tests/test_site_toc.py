"""Prose pages with several sections get an "On this page" list (site/_includes/toc.html)."""

import re
from pathlib import Path

import pytest

SITE = Path(__file__).resolve().parent.parent / "site"
SECTION_WITH_H2 = re.compile(r'<section id="[^"]+">\s*<h2')
# With or without parameters, such as skip=.
INCLUDE = re.compile(r"\{% include toc\.html [^%]*%\}")


def prose_pages():
    for path in sorted(SITE.glob("**/index.html")):
        if any(part in {"_site", "vendor", "node_modules"} for part in path.parts):
            continue
        text = path.read_text()
        if '<div class="prose' in text and len(SECTION_WITH_H2.findall(text)) >= 2:
            yield path


PAGES = list(prose_pages())


def test_finds_the_explainer_pages():
    names = {p.parent.relative_to(SITE).as_posix() for p in PAGES}
    assert {"about", "privacy", "how/bills", "how/voting"} <= names


@pytest.mark.parametrize("path", PAGES, ids=lambda p: p.parent.relative_to(SITE).as_posix())
def test_prose_page_has_contents_before_its_text(path):
    text = path.read_text()
    if "wide" in re.search(r'<div class="(prose[^"]*)"', text).group(1):
        pytest.skip("full-width figures; no side column")
    toc = INCLUDE.search(text)
    assert toc, "add {% include toc.html %} just before <div class=\"prose\">"
    assert toc.start() < text.find('<div class="prose')
