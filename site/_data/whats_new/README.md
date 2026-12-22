# What's new entries

New pages and features, listed on `/whats-new/` newest first by date. One
file per entry, so feature PRs each add a file instead of editing the same
lines. Jekyll reads only the `.yml` files here; this README is skipped.

Name the file `YYYY-MM-DD-short-slug.yml` (the date, then a few words of
the title). The name only keeps the folder tidy: the date inside the file
places the entry.

```yaml
date: 2026-12-15            # the day it went live, in Eastern time (YYYY-MM-DD)
order: 2                    # optional: same-day entries show the highest first
title: How far bills get    # short, sentence case
text: One or two sentences on what readers can now see or do.
href: /bills/               # a path on this site
cta: See the counts         # the link's short action label
```

- **date** is the day it went live, never a later date to move it up the
  list (a test checks none is in the future).
- **order** sets the order among entries with the same date: the highest
  first, and an entry without one counts as 0. To put a new entry above
  others from the same day, give it the next number up. Entries with the
  same date and order show by file name.
- **href** must start with `/` and lead to a page on this site (a test
  checks). The `/how/` hub also shows the newest entries whose link is an
  explainer under `/how/`.

Only things worth announcing get an entry: a new page, list, chart or
feature readers can use or notice, not fixes or refactors. A feature PR
drafts its entry for Rachel to edit (CLAUDE.md, "What's new entries").

Wording (STYLE.md): facts only, neutral, no naming the news event that
prompted a feature.
