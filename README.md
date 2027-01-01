# yeas-and-nays

Open data pipeline for U.S. congressional roll call votes. Powers the Yeas &amp; Nays Bluesky bot and yeasandnaysdata.com.

Covers the 119th Congress (2025–2027) and the 120th (2027–2029): every House and Senate roll call vote, every member's position, and whether each member voted with or against their party's majority.

## Pipeline

```
make all      # ingest -> stage -> model -> export
```

| Step | Command | What it does |
| --- | --- | --- |
| Ingest | `make ingest` | Downloads House Clerk roll call XML, Senate roll call XML, [congress-legislators](https://github.com/unitedstates/congress-legislators) member data, and, from the [Congress.gov API](https://api.congress.gov/), bill details (sponsor, cosponsors), Congressional Research Service summaries, each bill's actions (for its path from introduction to law), each bill's official text versions, the sponsor of each Senate amendment with a roll call (fetched once), and the bills each member introduced, plus the House and Senate floor schedules, the Supreme Court's argument calendars, and GovInfo's status data for every bill and resolution (for the bill funnel), into `data/raw/` (gitignored). Incremental: re-fetches only the most recent votes to pick up corrections, and summaries for recently voted bills or once a week. The Congress.gov step needs `CONGRESS_API_KEY`; without it that step is skipped. |
| Stage | `make stage` | Parses raw files into flat Parquet under `data/staged/` (gitignored). Values kept as recorded. |
| Model | `make model` | `dbt build` in `transform/`: builds DuckDB models and runs unit and data tests. |
| Export | `make export` | Writes JSON from the marts into `data/out/` (committed). Before overwriting a vote's file, compares it with the new one: a changed result, count or member position is logged as a correction in `data/out/corrections.json` and on the vote's page. |

Requires [uv](https://docs.astral.sh/uv/). Python, site plugin and site JS tests: `make test`, with Node 22.22 or later for the JS tests (CI runs them on every PR and push to `main`). `make datatest` checks the site's definitions and district map against the exported data (CI runs it after each data run, and when a file it reads changes). Changes land through pull requests after a pre-push review; `.claude/pre-push.md` sets this repo's review focus.

## Sources

- **House:** Office of the Clerk, `clerk.house.gov/evs/{year}/rollNNN.xml`
- **Senate:** `senate.gov/legislative/LIS/roll_call_votes/`
- **Members:** `unitedstates/congress-legislators` (current and historical), the YAML files on its `main` branch
- **Floor schedules:** House Majority Leader's weekly schedule, `docs.house.gov/floor/` (this week and next); Senate session days (`senate.gov/legislative/schedule/floor_schedule.xml`) and daily floor activity (`senate.gov/legislative/LIS/floor_activity/`, last 10 session days, not counting days with only sessions of 5 minutes or less), read for cloture motions filed and voted on; the House Clerk's floor proceedings for this week's legislative days and the latest one (`clerk.house.gov/floor/`), read for when the House convened and next convenes, for scheduled measures decided without a roll call, and for who made the motion a roll call decided
- **District map:** Census Bureau congressional district boundaries (119th: cartographic boundary file `cb_2024_us_cd119_500k`; 120th: 2026 TIGER/Line `tl_2026_{state}_cd120`), place boundaries (`cb_2024_us_place_500k`) and 2024 city and town population estimates; see `scripts/build_district_map.py`
- **ZIP code search:** Census Bureau ZIP Code Tabulation Area to block relationship file (`tab20_zcta520_tabblock20_natl`) and block equivalency files for each Congress's districts (`NationalCD119`, `NationalCD120`), checked against the 119th ZCTA-to-district relationship file (`tab20_cd11920_zcta520_natl`); see `scripts/build_zip_lookup.py`
- **Bills:** Congress.gov API, `/bill/{congress}/{type}/{number}`, `.../summaries`, `.../actions`, `.../text`, `/amendment/{congress}/samdt/{number}`, `/member/{bioguide_id}/sponsored-legislation`, and `/member/{bioguide_id}/cosponsored-legislation` (key sent as the `X-Api-Key` header)
- **Every bill and resolution (bill funnel, cosponsor dates):** GovInfo's BILLSTATUS bulk data (`govinfo.gov/bulkdata/BILLSTATUS/{congress}/{type}/`), one zip per Congress and measure type from the 108th Congress (2003) on, kept as each measure's introduced date and Library of Congress actions, plus, for the Congresses on the site, each cosponsor and the date they signed on; the Congress in session refetched weekly, past Congresses once
- **Campaign finance:** the FEC's OpenFEC API, `/candidate/{id}/totals/?election_full=true` (every election's totals) and `/schedules/schedule_a/by_state/by_candidate/` (itemized individual contributions by state, newest election), for members of the Congress in session with an FEC candidate ID; each member refetched weekly, at most 60 a run (key sent as the `X-Api-Key` header)
- **Lobbying reports:** LDA.gov's Lobbying Disclosure Act API, `/api/v1/filings/`, every quarterly report (LD-2), amendment and termination for the years of the Congresses on the site, read in the order posted from where the last run stopped, a few minutes a run (15 requests a minute, or 120 with the optional key, sent as the `Authorization` header). Reports name bills only in free text, so staging finds the bill numbers in each lobbying activity's description (`yan.measures.find_measures`)
- **Committee meetings:** Congress.gov API, `/committee-meeting/{congress}` and `/committee-meeting/{congress}/{chamber}/{event_id}`, this Congress and the next, fetched when new or updated
- **Supreme Court oral arguments:** `supremecourt.gov`: the monthly argument calendars (PDF, read for the docket numbers they link to; this term's and later, refetched from last month's on), each case's docket (`/RSS/Cases/JSON/{docket}.json`, refetched until argued), and the term's lists of argument transcripts and audio

## Models

| Model | Grain | Key |
| --- | --- | --- |
| `members` | one row per member who served in a Congress on the site (`seeds/congresses.csv`), with their last one | `bioguide_id` |
| `votes` | one row per roll call vote | `vote_id`, e.g. `h119-1-0042`, `s119-2-0107` |
| `positions` | one row per member per vote | `vote_id` + `bioguide_id` |
| `bills` | one row per bill or resolution with a recorded vote: sponsor, introduced date, cosponsor count | `bill_id`, e.g. `119-hr-1013` |
| `sponsored_bills` | one row per bill or resolution a member introduced in a Congress on the site, with its latest action and latest roll call | `bioguide_id` + `bill_id` |
| `sponsored_lists` | one row per member per Congress whose sponsored list has been fetched (a failed fetch leaves none) | `bioguide_id` + `congress` |
| `cosponsored_bills` | one row per bill or resolution a member cosponsored in a Congress on the site, with the date they signed on, its latest action and latest roll call | `bioguide_id` + `bill_id` |
| `cosponsored_lists` | one row per member per Congress whose cosponsored list has been fetched (lists fill in over several runs) | `bioguide_id` + `congress` |
| `vote_summaries` | one row per vote on a bill with a CRS summary: the summary of the version in effect on the vote date | `vote_id` |
| `senate_amendment_sponsors` | one row per Senate roll call on an amendment (or a motion about one) whose sponsor Congress.gov names and who is on that roll call | `vote_id` |
| `bill_version_summaries` | one row per CRS summary of a bill or resolution with a recorded vote (one per version CRS summarized), oldest first, flagging a summary carried forward word for word | `bill_id` + `summary_order` |
| `bill_text_versions` | one row per official text version of a bill or resolution with a recorded vote, oldest first, with links to its text and PDF on Congress.gov | `bill_id` + `version_order` |
| `bill_lobbying_filings` | one row per bill or resolution with a recorded vote and each current lobbying report that names it (the newest filing for each registrant, client and quarter, so an amendment replaces the report it amends), matched by bill number as the filer wrote it | `bill_id` + `filing_uuid` |
| `bill_lobbying` | one row per bill or resolution with a recorded vote that any current lobbying report names: organizations (clients, each once) and reports that named it, and the median number of organizations among the Congress's named measures | `bill_id` |
| `bill_milestones` | one row per bill or resolution with a recorded vote per step it has reached toward law (introduced, committee, passed or failed in each chamber, differences, President, veto, override, law), with its dates, from Congress.gov actions and this site's roll calls | `milestone_id`, e.g. `119-hr-1:passed_house` |
| `laws_and_vetoes` | one row per bill or joint resolution with a recorded vote per outcome at the President's desk (became law, vetoed, pocket vetoed), with its date and the law number from Congress.gov's actions | `outcome_id`, e.g. `119-hr-185:became_law` |
| `awaiting_president` | one row per bill or joint resolution with a recorded vote presented to the President with no outcome yet, with the presented date and the last of the ten days (Sundays excepted) to act | `bill_id` |
| `bill_stages` | one row per bill and resolution introduced in each Congress from the 108th on (GovInfo BILLSTATUS), with the date it reached each step of the bill funnel or a later one: introduced, past committee, passed one chamber, passed both, became law | `bill_id` |
| `bill_funnel` | one row per Congress, measure group (bills and joint resolutions, concurrent resolutions, simple resolutions) and step: measures that reached it or a later step, in all and by the same point in the term as the newest Congress | `funnel_id`, e.g. `119-bills:became_law` |
| `policy_area_introduced` | one row per Congress on the site and CRS policy area (or "Not yet assigned"): measures introduced, as `bill_stages` counts them, and how many had a roll call on the site | `congress` + `area` |
| `vote_trends_monthly` | one row per Congress, chamber and month with a roll call: roll calls, how often the two caucuses' majorities voted on opposite sides or the same side, and Not Voting positions | `congress` + `chamber` + `month` |
| `member_stats` | one row per member per Congress with a recorded position: roll calls, votes cast, missed votes %, voted with party majority % | `bioguide_id` + `congress` |
| `member_congresses` | one row per member per Congress on the site they served in or voted in: dates of service and `member_stats` | `bioguide_id` + `congress` |
| `floor_schedule` | one row per item that may come up for a vote: House weekly schedule items (removed items dropped) and Senate cloture motions filed but not yet voted on, each with the roll call that followed, or the House's decision without one, if any | `item_id`, e.g. `h-2026-11-16-409831`, `s-pn1272-3`, `s-h-r-2347-measure` |
| `senate_sessions` | one row per time the Senate convened this session, with when it's set to convene next, and whether that sitting and the next are pro forma sessions (the one place that rule lives; a Senate roll call during a flagged sitting overrides senate.gov's flag) | `convene_time_et` |
| `house_floor_days` | the House's latest legislative day: when it convened, whether it has adjourned, and when it next convenes | `legislative_day` |
| `house_floor_motions` | one row per motion made and per result of a motion in the Clerk's floor proceedings on hand, with the kind of motion, the member as the Clerk names them, and the roll call a result names | `action_id` |
| `house_clerk_names` | the names the Clerk lists House members by in its roll calls ("Carter (GA)"), with the dates of the first and last vote each was used in, for matching a mover to a member | `congress` + `clerk_name` + `bioguide_id` + `state` |
| `session_days` | one row per time a chamber convened, from the floor files on hand (the Senate's session; the House's days this week, one row per legislative day), with when it adjourned and the Senate's pro forma flag | `chamber` + `convene_time_et` |
| `committee_meetings` | one row per House and Senate committee meeting, with whether it's closed to the public (Senate: the meeting type; House: the official title says so) | `meeting_id`, e.g. `s-338910` |
| `committee_meeting_committees` | one row per committee per meeting | `meeting_id` + `system_code` |
| `supreme_court_arguments` | one row per Supreme Court case on a saved argument calendar or transcript or audio list, with its argument date (argued, or set for argument) and links to the Court's docket, question presented, transcript and audio | `docket`, e.g. `25-840` |

**Joining members across chambers.** House records carry the Bioguide ID. Senate records carry an LIS member ID, which is mapped to the Bioguide ID through congress-legislators. Party and caucus are taken from the term (or, for a mid-term party change, the affiliation period) in effect on the vote date.

**Voted against party majority.** For each vote, each caucus's majority position is whichever of yes/no more of its members cast; Present and Not Voting are not counted. Independents are grouped with the party they caucus with. `voted_against_party_majority` is true when a member voted yes/no opposite to their caucus majority, false when with it, and null when it doesn't apply (the member didn't vote yes/no, the caucus was tied, or the vote wasn't a yes/no question, such as an Election of the Speaker).

## Output (`data/out/`)

| File | Contents |
| --- | --- |
| `meta.json` | Vote and member counts, latest roll number per chamber, Congress and session |
| `members.json` | All members, with their stats for their last Congress and `congresses`: dates and stats for each Congress, newest first |
| `members/{bioguide_id}.json` | One member: the bills and resolutions they introduced and cosponsored, one group per Congress, newest first (each is null until a list is first fetched), their Congressional Directory biography, and their current committee assignments |
| `committees.json` | Current House, Senate and joint committees from congress-legislators, each with its members (majority first, by rank) and its subcommittees and theirs |
| `closed_meetings.json` | Committee meetings closed to the public, this Congress and later, earliest first, each with its committees and its Congress.gov link |
| `hearings.json` | Committee hearings open to the public (House hearings and Senate open hearings), this Congress and later, earliest first, each with its committees, its witnesses as listed (House only; the API lists no Senate witnesses), its Congress.gov link and its video link once posted |
| `senate_floor_actions.json` | Bills and resolutions the Senate passed, agreed to or concurred in by unanimous consent or voice vote (no roll call), from its daily floor log, newest first; kept once logged, as senate.gov keeps the log only for the current session |
| `senate_voice_confirmations.json` | Per day, the nominations the Senate confirmed by voice vote, the people they name and how many of each were military, from its daily floor log, newest first; kept once logged; starts Jan. 3, 2026 (backfilled once by `yan.ingest.senate_confirmations_backfill`) |
| `laws_and_vetoes.json` | Bills and joint resolutions with a recorded vote that became law, were vetoed or were pocket vetoed, newest first, each with its law number (once Congress.gov lists it) and its latest roll call on the site, for `/votes/laws/` and the bot; and those presented to the President with no outcome yet, with their ten-day deadline (`awaiting`), for `/votes/laws/` |
| `supreme_court_arguments.json` | Supreme Court cases on its argument calendars and transcript and audio lists, earliest first, with links to the Court's documents, for `/supreme-court/` |
| `floor_schedule.json` | `floor_schedule` items with display labels, when the Senate next convenes, and each chamber's floor status (when it convened if it hadn't adjourned, else when it next convenes), for the home page's floor band |
| `session_days.json` | Each time the House and Senate convened, by chamber, oldest first, with when it adjourned and the Senate's pro forma flag; kept once logged, as the floor files on hand cover only the current session (Senate) or week (House); the House's starts Jan. 3, 2025 (backfilled once by `yan.ingest.house_days_backfill`) |
| `house_floor_motions.json` | Motions made on the House floor (and who made each, as the Clerk names them) and the results of motions, from the Clerk's floor proceedings, oldest first; a House vote's file names who made the motion it decided (`motion_by`) or offered its amendment (`amendment_by`, from the roll call) when the name matches one member, and a Senate amendment vote's file names the amendment's sponsor from Congress.gov (`amendment_by`, the `senate_amendment_sponsors` mart) when the roll call lists that senator (`yan.export.movers`); kept once logged, as the floor files on hand cover only the current week; starts Jan. 3, 2025 (backfilled once by `yan.ingest.house_motions_backfill`) |
| `votes.json` | All votes: metadata, official tallies, source links, newest first |
| `bills/{bill_id}.json` | One bill or resolution whose chambers passed different versions: each official text version and each CRS summary of a version, oldest first |
| `votes/{vote_id}.json` | One vote: metadata, totals by party, caucus majority positions, members who voted against their party majority, every member's position as recorded, the party, caucus and seat held on the vote's date by members whose latest differ, and the CRS summary of the measure (HTML reduced to formatting tags), or null; on a Speaker election, also the votes for each candidate by party |

Output is deterministic: re-running with no new votes produces no diff.

## Bot

The Bluesky bot reads `data/out/` and applies the post rules in [STYLE.md](STYLE.md).

```
uv run yan bot preview -n 10 [--vote ID]   # the 10 most recent postable votes
uv run yan bot run                          # dry run: print posts for votes not yet handled
uv run yan bot run --publish                # post them and advance state
uv run yan bot init                         # start from the latest vote
```

State (`data/bot/state.json`, committed) records the last vote handled per chamber, posted or skipped, so a vote is never posted twice. A dry run never advances it. When publishing, the bot posts in order, one post every 10 minutes and at most 5 per run; skips anything its recent Bluesky posts already cover; and refuses to post a backlog older than 3 days (run `yan bot init` first).

After the votes, the bot posts each new entry in `laws_and_vetoes.json` (a measure with a recorded vote that became law or was vetoed), linked to the measure's latest roll call, within the same post limit (`src/yan/bot/laws.py`). State lists the outcome IDs handled (`laws.handled`); the first run that finds the file marks everything already in it handled, so nothing is backfilled. An outcome first seen more than 30 days after its date, or with no vote page to link, is marked handled without a post. The artifact check lets the list only grow, and only by outcomes in the file.

Then it replies to its own vote posts with corrections (`src/yan/bot/corrections.py`): each new entry in `corrections.json` that changed a vote's result or counts gets a reply under the bot's post of that vote, found among its last 100 posts, giving the new tally with the old one. A vote with no post found, a positions-only change, a Speaker ballot or a correction first seen more than 3 days ago is marked handled without a reply. Last, it posts each new note written by hand in `site/_data/notes.yml` once, linking `/notes/`, after that page shows it (`src/yan/bot/notes.py`); notes the site writes from the floor data aren't posted, nor a note first seen more than 2 days after its date. State lists the IDs handled for each (`corrections.handled`, `notes.handled`), and like laws, the first run with each marks everything on file handled. The artifact check lets each list only grow; corrections only by entries in `corrections.json` (it has no YAML parser to read the notes).

Each post ends with a link to the vote's page on the site and carries a link card for that page. The bot builds the card from the page's Open Graph title, description and image, as the Bluesky app does when you paste a URL (`src/yan/bot/card.py`). If the card or its image can't be read, the post goes out without one and the run logs a warning.

## Site

`site/` is a Jekyll site that reads `data/out/` directly (`site/_plugins/yan_data.rb`, with its helpers in one file per page area in `site/_plugins/yan_data/`) and generates a page per vote (`/votes/{congress}/{chamber}/{session}/{roll}/`) and per member (`/members/{bioguide_id}/`), plus the home page, the vote and member indexes, and About. The plugin only joins and arranges the pipeline's data; every count and definition comes from the models above. Filters are plain JavaScript over rows already in the page, so everything is readable without it. Colors come from `site/assets/css/tokens.css`; brand assets are linked from `brand/`.

`/find/` is a map of every House district, each paired with its current representative. The shapes, city labels and each district's largest cities and towns are prebuilt into `site/_maps/{congress}.json` by `uv run scripts/build_district_map.py`, run again only when district lines change; the site draws the map for the Congress in session (`data/out/meta.json`), so the 120th Congress lines took over at the switch to the 120th; until congress-legislators lists the new terms, the map pairs them with the outgoing members. The script can keep a state's 119th lines for the 120th where the Census Bureau's 2026 file doesn't match the plan used in the 2026 election (`KEEP_119`; empty since Missouri's file was updated). The map scripts pin their libraries in a `.py.lock` file next to them.

The page's ZIP code search runs in the browser from `site/assets/maps/zip-{congress}.json`, built by `uv run scripts/build_zip_lookup.py` from Census files that place each census block in a ZIP Code Tabulation Area (ZCTA) and in a district. A ZCTA lists every district it has land in, so a split ZIP code shows all its districts and the reader chooses; the page never picks one. The Census Bureau publishes its own ZCTA-to-district file only for the 119th Congress, so the script builds both Congresses the same way and stops unless its 119th result matches that file exactly, and unless each Congress's districts are the map's. Run it after `build_district_map.py`.

`/keep-up/` (linked from the main nav) explains the status board at `/board/` and the Bluesky bot, with a picture of each board screen. The pictures are committed WebP files in `site/assets/img/board/`, taken by `uv run scripts/board_screenshots.py` from a built site (`make site` first) in headless Chromium; it also writes the date taken to `site/_data/board_screenshots.yml` for the caption. Run it again when a board screen changes.

`/search/` searches the whole site with [Pagefind](https://pagefind.app), a static index built from the finished pages after `jekyll build` (pinned in `site/package-lock.json`). Each page is indexed under a "Show" label (`search_type` in its front matter; `search: false` leaves it out), and long lists such as a vote's roll call are marked `data-pagefind-ignore` so a member's name doesn't match every vote. `make site-serve` has no index, so its search page says search isn't available.

Text pages (About, Privacy and the How things work pages) keep their text at 720px wide for readable lines. `{% include toc.html %}`, placed just before `<div class="prose">`, adds an "On this page" list of the page's `<section id>`s that start with an `<h2>`. From 1024px wide it sits in a sticky column at the right, and narrower screens show it above the text. The dictionary lists its terms there instead. `tests/test_site_toc.py` checks that every such page has the list. `/keep-up/` uses `<div class="prose wide">` instead, so the board pictures span the full column while its text stays 720px wide.

Explainer pages (How things work) can end with a house ad for one of the maker's other projects: `house_ad: true` in front matter adds the slot from `site/_includes/house-ad.html` at the end of `<main>`, with its stylesheet `site/assets/css/house-ads.css`. Every unit is in the page; a short inline script shows one at random per visit (the first without JavaScript). They are links only, with no third-party scripts, and never appear on vote, member or other data pages, which a test checks. KeepScore's copy is `site/_data/house_ad_keepscore.json`, committed with the year-round copy. Before each deploy, `yan house-ad` (`src/yan/house_ad.py`) replaces it with KeepScore's current copy from `keepscorebaseball.com/house-ad.json`, in season or off season, if that copy passes its checks (known fields, length limits, a link to a page on KeepScore's own https site, no redirect to another host). Otherwise the year-round copy stays and the build goes on. About has a "Who built this" card of the same projects instead.

The home page's "Most viewed votes" lists the vote pages with the most views on this site over the past 7 days (at least 10 each), from the site's Umami Cloud analytics. Before each deploy, `yan most-viewed` (`src/yan/most_viewed.py`) reads the page views per address through the dashboard's public share link, the same two requests the shared dashboard makes (not Umami's documented API, which needs a paid plan, so they may change without notice). It adds up each vote page's views, counting an address with extra parts after the roll number toward the vote's own page, and writes the ranked list to `site/_data/most_viewed.json`, which is not committed. On any failure it removes that file, the home page leaves the list out, and the build goes on. `make site` doesn't run it; run `uv run yan most-viewed` first to see the list locally.

Each vote page's map (By district on House votes, By state on Senate votes; each House district, or each senator's half of a state, filled with their vote) draws from a lighter copy of those shapes: `uv run scripts/build_vote_map.py` simplifies `site/_maps/{congress}.json` into `site/assets/maps/{congress}.json`, which the browser fetches once and caches. Run it after `build_district_map.py`. Only votes in the Congress of `data/out/meta.json` get the map, since members' districts are as of that Congress; every vote keeps the by-state table.

Every page has Open Graph and Twitter card tags for link previews. A vote page's card image shows its official title, result and tally, drawn by `yan cards` (`src/yan/cards.py`, with Pillow and the brand fonts in `src/yan/fonts/`) into `site/assets/cards/{vote_id}.png` before each build; the cards aren't committed. Quorum calls and Speaker elections, which have no Yea or Nay, use the brand card `brand/social/og-card-1200x630.png`, as every other page does.

Explainer videos for the YouTube channel ("What is cloture?") are text slides rendered from a script in `brand/video/<name>.yml` by `uv run python scripts/explainer_video.py <name>` (needs ffmpeg). A slide that defines a procedure names its entry in `site/_data/procedures.yml` rather than carrying its own text, so the video uses the site's wording, and each slide stays up long enough to read at about 150 words a minute. The script writes the MP4, an `.srt` caption file and the upload title and description to `build/video/<name>/`, which isn't committed.

```
make site-serve   # build and serve at http://localhost:4000 (needs Ruby and Bundler)
make site-search  # same, plus the search index, so /search/ works (also needs Node)
```

## Automation

`.github/workflows/pipeline.yml` runs hourly, started by an external scheduler (cron-job.org) through the workflow_dispatch API, and on demand: ingest → stage → `dbt build` → export → bot, then commits changes to `data/out/` and the bot state back to `main`. A failing dbt test stops the run before export and the bot. It runs as four jobs, so that no job running third-party code can reach what a later one trusts. `update` runs ingest, dbt and export with a read-only token and no Bluesky credentials, and uploads `data/out` as an artifact. `verify` checks that artifact with `scripts/check_data_artifact.py` (standard library only): only the files export writes, size caps, valid JSON, and a new vote's result and counts, or a result or count that changed since the last commit, matching the vote's official roll call file from the House Clerk or senate.gov, and a new or changed `motion_by` naming the member that House roll call file lists by the name on the motion line. `post` runs only the bot, from `main`'s code and the verified data, with the Bluesky credentials and a read-only token, and uploads the new bot state. `commit`, the only job that can push, runs no third-party code: it checks the data and the bot state again without the network (state that never moves back to an earlier vote) and commits both. Later jobs download the data by artifact ID, so each gets the bytes `verify` checked. The raw-data cache is saved even when a later step fails, so a retry picks up where ingest left off. Every job checks out `main`'s tip rather than the commit the run was dispatched at, so a run queued behind another starts from the data that run committed, and runs `main`'s latest code.

| Setting | Type | Purpose |
| --- | --- | --- |
| `BOT_PUBLISH` | repository variable | `true` to publish to Bluesky. Unset or anything else: dry run, posts printed to the log. |
| `BLUESKY_HANDLE`, `BLUESKY_APP_PASSWORD` | `pipeline` environment secrets | Bluesky account; passed to the `post` job's bot step only when publishing. |
| `CONGRESS_API_KEY` | `pipeline` environment secret | Congress.gov API key for bill details and summaries; passed to the ingest step only. |
| `FEC_API_KEY` | `pipeline` environment secret | api.data.gov key for the FEC's OpenFEC API (members' campaign finance totals); passed to the ingest step only. Without it the FEC step is skipped. |
| `LDA_API_KEY` | `pipeline` environment secret, optional | LDA.gov API key (lobbying reports; register at lda.gov/api/register); passed to the ingest step only. Without it lobbying reports are fetched at the slower anonymous rate (15 requests a minute, by IP). |

The `pipeline` environment's deployment branches are limited to `main`, so a run from any other branch can't read its secrets.

`.github/workflows/watchdog.yml` runs every four hours on GitHub's own schedule and fails when the last successful data run on `main` finished more than six hours ago (`scripts/check_pipeline_freshness.py`), so a stopped external scheduler doesn't go unnoticed: without dispatches no workflow runs, so nothing else fails. GitHub emails a failed scheduled run to whoever last changed its cron line.

`.github/workflows/site.yml` builds the site and deploys it to GitHub Pages after each successful data run, and on pushes that change `site/`. Pages must be set to deploy from GitHub Actions.

`.github/workflows/test.yml` runs `pytest` and the site plugin tests on every pull request and push to `main`. dbt tests run in the hourly data job.

## License

The code is under the MIT License (`LICENSE`). The site's own writing and charts (page text, explainers and graphics, not the official records or CRS summaries it shows) are under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/): they may be reused with credit to Yeas & Nays. To the extent this project holds any rights in it, the exported data in `data/out/` is dedicated to the public domain under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/); its sources are U.S. government records and congress-legislators (also CC0). The files and their fields are described at [yeasandnaysdata.com/data/](https://yeasandnaysdata.com/data/).

The Yeas & Nays name, wordmark and logos (the files in `brand/`) are not covered by the MIT License or CC BY 4.0 above. All rights in them are reserved; please don't use them in a way that suggests your project is this one or is endorsed by it.
