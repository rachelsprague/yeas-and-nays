"""Run the bot against data/out/.

    yan bot preview [-n 10] [--vote ID ...]   the N most recent postable votes, ignoring state
    yan bot run                               dry run: print posts for votes not yet handled
    yan bot run --publish                     post them to Bluesky and advance state
    yan bot init                              mark everything up to the latest vote as handled

Dry runs print only: nothing is published and state is never advanced.
"""

import datetime as dt
import json
import time
from dataclasses import dataclass, replace
from pathlib import Path

from yan.bot import laws
from yan.bot import state as bot_state
from yan.bot.card import fetch_card
from yan.bot.format import (MAX_GRAPHEMES, NoCandidateTally, PostTooLong, display_url, format_post, grapheme_length,
                            vote_page_url)
from yan.bot.rules import Decision, decide
from yan.config import OUT_DIR

# STYLE.md pacing: at most one post every ~10 minutes, in order. A run posts
# at most MAX_POSTS_PER_RUN so it finishes before the next hourly run; any
# remaining votes are picked up then.
POST_INTERVAL_SECONDS = 600
MAX_POSTS_PER_RUN = 5
# Refuse to publish a backlog older than this. Dry runs don't advance state,
# so if publishing is switched on long after `yan bot init`, re-run init
# rather than posting weeks-old votes.
MAX_BACKLOG_AGE = dt.timedelta(days=3)


@dataclass
class Candidate:
    vote: dict
    decision: Decision


def load_votes(out_dir: Path = OUT_DIR) -> list[dict]:
    """All votes, oldest first."""
    votes = json.loads((out_dir / "votes.json").read_text())["votes"]
    return sorted(votes, key=lambda v: (v["vote_time_et"], v["chamber"], v["roll_number"]))


def load_vote_doc(vote_id: str, out_dir: Path = OUT_DIR) -> dict:
    return json.loads((out_dir / "votes" / f"{vote_id}.json").read_text())


def render(vote_id: str, out_dir: Path = OUT_DIR) -> tuple[Decision, str | None]:
    doc = load_vote_doc(vote_id, out_dir)
    decision = decide(doc["vote"])
    if not decision.post:
        return decision, None
    try:
        return decision, format_post(doc, decision)
    except PostTooLong:
        # Skip it like any unposted vote, so state still advances past it and
        # later runs aren't stuck on the same vote.
        return replace(decision, post=False, reason=f"too long to post in {MAX_GRAPHEMES} characters"), None
    except NoCandidateTally:
        return replace(decision, post=False, reason="Speaker ballot with no clear tally by candidate"), None


def print_post(vote: dict, decision: Decision, text: str | None) -> None:
    print(f"--- {vote['vote_id']}  {vote['vote_date']}  [{decision.reason}]")
    if text is None:
        print("(skipped)")
    else:
        print(text)
        print(f"({grapheme_length(text)}/300)")
    print()


def preview(n: int = 10, extra: list[str] | None = None, out_dir: Path = OUT_DIR) -> None:
    votes = load_votes(out_dir)
    postable = [v for v in reversed(votes) if decide(v).post][:n]
    chosen = {v["vote_id"] for v in postable}
    for vote_id in extra or []:
        if vote_id not in chosen:
            postable.append(next(v for v in votes if v["vote_id"] == vote_id))
            chosen.add(vote_id)
    print(f"DRY RUN: {len(postable)} posts (the {n} most recent postable votes"
          f"{' plus ' + ', '.join(extra) if extra else ''}). Nothing is published.\n")
    for vote in postable:
        decision, text = render(vote["vote_id"], out_dir)
        print_post(vote, decision, text)


def is_live(url: str) -> bool:
    """Whether the page is up on the site, so a post never links a 404."""
    return _page_status(url) == 200


def is_missing(url: str) -> bool:
    """Whether the site answers that the page doesn't exist. A failed request,
    a server error or a redirect off the site doesn't count."""
    return _page_status(url) == 404


def _page_status(url: str) -> int | None:
    """The page's HTTP status, or None if the request failed or left the site's host."""
    import httpx

    from yan.http import get_on_host, redirect_target

    # Follows redirects so a change of scheme or path doesn't read as "not
    # live", but only on the same host and never from https to http: a lapsed
    # domain can redirect to a parking page that answers 200.
    try:
        resp = get_on_host(url)
    except httpx.HTTPError as exc:
        print(f"Page check failed for {url}: {type(exc).__name__}")
        return None
    if resp.has_redirect_location:
        target = redirect_target(resp)
        print(f"Page check for {url}: not following a redirect to {target.scheme}://{target.host}")
        return None
    if resp.status_code != 200:
        print(f"Page check for {url}: HTTP {resp.status_code}")
    return resp.status_code


def pending(state: dict, out_dir: Path = OUT_DIR) -> list[dict]:
    return [v for v in load_votes(out_dir) if bot_state.is_new(v["vote_id"], state[v["chamber"]])]


def run(state_path: Path = bot_state.STATE_PATH, out_dir: Path = OUT_DIR, publish: bool = False,
        publisher=None, sleep=time.sleep, today: dt.date | None = None, page_live=None,
        page_missing=None, link_card=None) -> None:
    state = bot_state.load(state_path)
    missing = [c for c in bot_state.CHAMBERS if state[c] is None]
    if missing:
        raise SystemExit(
            f"No bot state for {', '.join(missing)} in {state_path}. Run `yan bot init` to start "
            "from the latest vote; otherwise every vote in the Congress would be queued."
        )
    outcomes = laws.load_outcomes(out_dir)
    if state[bot_state.LAWS] is None and outcomes is not None:
        # First run with laws and vetoes: everything already on file is old news. Not before
        # the file exists, or an empty list would leave every outcome in it to post later.
        state[bot_state.LAWS] = [o["outcome_id"] for o in outcomes]
        if publish:
            print(f"No law state yet: marking the {len(outcomes)} laws and vetoes on file as handled.\n")
            bot_state.save(state, state_path)
        else:
            print(f"No law state yet: publishing would mark the {len(outcomes)} laws and vetoes on file "
                  "as handled.\n")
    queue = pending(state, out_dir)
    handled = set(state[bot_state.LAWS] or [])
    law_queue = [o for o in outcomes or [] if o["outcome_id"] not in handled]
    today = today or dt.date.today()
    if not publish:
        _dry_run(queue, out_dir)
        _dry_run_laws(law_queue, out_dir, today)
        return

    oldest = min((dt.date.fromisoformat(v["vote_date"]) for v in queue), default=today)
    if today - oldest > MAX_BACKLOG_AGE:
        raise SystemExit(
            f"Refusing to publish: pending votes go back to {oldest}, older than "
            f"{MAX_BACKLOG_AGE.days} days. Run `yan bot init` to start from the latest vote."
        )

    if publisher is None:
        from yan.bot.publish import BlueskyPublisher

        publisher = BlueskyPublisher()
    page_live = page_live or is_live
    page_missing = page_missing or is_missing
    link_card = link_card or fetch_card
    already_posted = publisher.recent_links()
    print(f"PUBLISHING: {len(queue)} new votes since last run (at most {MAX_POSTS_PER_RUN} posts).\n")
    posts = 0
    for vote in queue:
        decision, text = render(vote["vote_id"], out_dir)
        if text is None and decision.kind != "skip":
            # A vote the rules would post that couldn't be (e.g. too long): log why.
            print_post(vote, decision, text)
        if text is not None:
            if posts == MAX_POSTS_PER_RUN:
                print("Post limit reached; remaining votes wait for the next run.")
                break
            url = vote_page_url(vote)
            # Posts made before they linked our vote page end with the official record's URL.
            if {text.rsplit("\n", 1)[-1], display_url(vote["source_url"])} & already_posted:
                print(f"--- {vote['vote_id']}  already on Bluesky; not posting again\n")
            elif not page_live(url):
                # The newest pending vote, posted or not: every vote has a page.
                newest = queue[-1]
                if newest is not vote and page_live(vote_page_url(newest)) and page_missing(url):
                    # The site has deployed a later vote's page, so this one
                    # isn't waiting on a deploy: it's missing. Skip it rather
                    # than hold every later post. Only a 404 counts, so a
                    # failed request or server error doesn't drop a post.
                    print(f"--- {vote['vote_id']}  page missing ({url}) though a later vote's page is live; skipped\n")
                    # Shows on the Actions run page, without failing the run.
                    print(f"::warning::Bot skipped {vote['vote_id']}: its page {url} is missing")
                else:
                    # The site deploys after this run commits its data, so a new
                    # vote's page isn't up yet. Stop here, keeping posts in order;
                    # the next run posts it once the page is live.
                    print(f"--- {vote['vote_id']}  page not live yet ({url}); it and later votes wait for the next run")
                    break
            else:
                if posts:
                    sleep(POST_INTERVAL_SECONDS)
                publisher.post(text, url, link_card(url))
                posts += 1
                print_post(vote, decision, text)
        # Save after every vote handled, so a failure later in the run
        # never causes a repost.
        state[vote["chamber"]] = vote["vote_id"]
        bot_state.save(state, state_path)
    posts = _publish_laws(law_queue, state, state_path, out_dir, publisher, posts, today, sleep, page_live,
                          link_card)
    print(f"Published {posts} posts.")


def _votes_by_id(out_dir: Path) -> dict[str, dict]:
    return {v["vote_id"]: v for v in load_votes(out_dir)}


def render_outcome(outcome: dict, votes_by_id: dict, today: dt.date) -> tuple[str, str | None, str | None]:
    """(why, text, url): the post and the page it links, or text None with why it's skipped."""
    url = laws.page_url(outcome, votes_by_id)
    reason = laws.skip_reason(outcome, url, today)
    if reason:
        return reason, None, url
    try:
        return outcome["outcome"], laws.format_outcome_post(outcome, url), url
    except PostTooLong:
        return f"too long to post in {MAX_GRAPHEMES} characters", None, url


def print_outcome(outcome: dict, why: str, text: str | None) -> None:
    print(f"--- {outcome['outcome_id']}  {outcome['outcome_date']}  [{why}]")
    print("(skipped)" if text is None else f"{text}\n({grapheme_length(text)}/300)")
    print()


def _publish_laws(queue: list[dict], state: dict, state_path: Path, out_dir: Path, publisher, posts: int,
                  today: dt.date, sleep, page_live, link_card) -> int:
    """Post each new law or veto, oldest first, after the run's vote posts and within the
    same post limit and pacing. Returns the run's post count so far."""
    if not queue:
        return posts
    print(f"{len(queue)} new laws and vetoes.\n")
    votes_by_id = _votes_by_id(out_dir)
    # Law posts link a vote page that vote posts link too, so they're told apart by headline.
    already_posted = publisher.recent_headlines()
    handled = set(state[bot_state.LAWS])
    # Votes this run left for the next one. A law post links its vote's page, and a vote whose
    # page is already in a recent post is skipped, so the law waits for its vote to go first.
    votes_waiting = {v["vote_id"] for v in pending(state, out_dir)}
    for outcome in queue:
        why, text, url = render_outcome(outcome, votes_by_id, today)
        if text is not None:
            if posts == MAX_POSTS_PER_RUN:
                print("Post limit reached; remaining laws and vetoes wait for the next run.")
                break
            if outcome["vote_id"] in votes_waiting:
                print(f"--- {outcome['outcome_id']}  its vote {outcome['vote_id']} isn't posted yet; it waits\n")
                continue
            if text.split("\n", 1)[0] in already_posted:
                print(f"--- {outcome['outcome_id']}  already on Bluesky; not posting again\n")
            elif not page_live(url):
                print(f"--- {outcome['outcome_id']}  page not live ({url}); it waits for the next run\n")
                continue
            else:
                if posts:
                    sleep(POST_INTERVAL_SECONDS)
                publisher.post(text, url, link_card(url))
                posts += 1
        print_outcome(outcome, why, text)
        handled.add(outcome["outcome_id"])
        state[bot_state.LAWS] = sorted(handled)
        bot_state.save(state, state_path)
    return posts


def _dry_run_laws(queue: list[dict], out_dir: Path, today: dt.date) -> None:
    if not queue:
        return
    print(f"DRY RUN: {len(queue)} new laws and vetoes. Nothing is published; state is not advanced.\n")
    votes_by_id = _votes_by_id(out_dir)
    for outcome in queue:
        why, text, _ = render_outcome(outcome, votes_by_id, today)
        print_outcome(outcome, why, text)


def _dry_run(queue: list[dict], out_dir: Path) -> None:
    posts = 0
    print(f"DRY RUN: {len(queue)} new votes since last run. Nothing is published; state is not advanced.\n")
    for vote in queue:
        decision, text = render(vote["vote_id"], out_dir)
        print_post(vote, decision, text)
        posts += decision.post
    if posts > 1:
        print(f"When publishing, these {posts} posts go out in order, one every "
              f"{POST_INTERVAL_SECONDS // 60} minutes, at most {MAX_POSTS_PER_RUN} per run.")


def init(state_path: Path = bot_state.STATE_PATH, out_dir: Path = OUT_DIR) -> dict:
    """Mark every vote and every law and veto on file as handled."""
    state = {chamber: None for chamber in bot_state.CHAMBERS}
    for vote in load_votes(out_dir):
        chamber = vote["chamber"]
        if bot_state.is_new(vote["vote_id"], state[chamber]):
            state[chamber] = vote["vote_id"]
    outcomes = laws.load_outcomes(out_dir)
    # Left unset with no file yet: the first run that has one marks its outcomes handled.
    state[bot_state.LAWS] = [o["outcome_id"] for o in outcomes] if outcomes is not None else None
    bot_state.save(state, state_path)
    return state
