# Yeas & Nays — Style Guide

Yeas & Nays reports recorded votes in the U.S. House and Senate. It states what happened, sourced from official records, and nothing more. Every post and page follows these rules regardless of party, topic, or outcome.

## Voice

- **State the facts:** result, tally, date, and source. Nothing else.
- **No adjectives or characterization.** Never "narrowly," "controversial," "sweeping," "slammed," "historic," "bipartisan win," etc.
- **Use official language.** Quote the vote question and measure title as the Clerk or Senate records them. Don't paraphrase what a bill "does." Bot headlines make three fixed changes to official Senate wording, and no others: a cloture title's "Motion to Invoke Cloture" and "Re:" give way to the headline's own "invokes cloture on," "Upon Reconsideration" moves to the end, and "Proceed" is capitalized the same way each time.
- **Bill summaries are the Congressional Research Service's, verbatim.** The site may show a CRS summary from Congress.gov exactly as published, credited to CRS and labeled with the bill version and date it describes. Never edit, shorten, or write our own summary. Bot posts don't include summaries.
- **Tie every result to its question.** A result applies to the question voted on, not necessarily the measure: "Motion to Refer: Passed," never a bare "Passed" under a measure's title. On the site, explain what each kind of vote decides using the fixed definitions in `site/_data/procedures.yml`, the same wording every time.
- **Party breaks are counts, not judgments.** "Voted against party majority: …" Never "broke ranks," "defied," or "crossed the aisle."
- **One template for every vote.** The same structure applies whichever party wins or what the topic is.
- **Always link the source.** Every post links the official vote record (or our vote page, which links the official record).
- **Names as officially listed,** with party and state: `Murkowski (R-AK)`. House members include district: `Lawler (R-NY-17)`.
- **Use the chamber's own terms.** House: "Yea / Nay" or "Aye / No" as recorded. Senate: "Yea / Nay." Always include "Present" and "Not Voting" counts on the site; in posts, include them only when nonzero.
- **No emoji, hashtags, or calls to action** ("contact your rep," "share this"). One exception, on the site only: every vote page has the same "Write to your members" tool. It fills a letter with only facts from the record (the roll call, the question, the member's recorded vote, the result, the source link) and leaves the message to the reader. It suggests no position or wording, appears identically on every vote, sends nothing and stores nothing. Bot posts and page copy never ask readers to act.
- **No commentary from the account.** It does not reply, quote-post, or repost others. Its one kind of reply is a correction under its own post (see Corrections below). Its only post written by hand outside the notes page is one pinned post that says what the account posts (see Pinned post below).

## Campaign finance and lobbying (site only)

The site may show what members' campaigns report to the Federal Election Commission and what organizations report under the Lobbying Disclosure Act. These figures are facts, but a figure placed next to a vote suggests the vote followed the money. These rules keep the two apart. The bot doesn't post money figures.

- **Never next to a vote.** Campaign money appears only on a member's page, and lobbying reports only on a measure's page, each in its own section with its own heading. Neither shares a table, card, or list with votes, tallies, or positions, and neither appears on a vote page or in a party breakdown.
- **Official categories and wording.** Use the FEC's labels as they appear in its data for sources of money (such as individual contributions, other committee contributions, party committee contributions, candidate contributions and loans) and for committee types, with the formal name beside a common one where they differ (connected PAC, which the FEC calls a separate segregated fund; Super PAC, an independent expenditure-only committee). No industry or interest-group labels, and no size labels ("large," "major," "big-money"). A PAC's own reported totals may appear as plain figures.
- **Contributors listed in full, alphabetically.** When a member's page names the committees that gave, it lists every one, in alphabetical order, each with its amount. Never a selection or an order by amount.
- **Every figure dated and sourced.** State the period or election cycle it covers and when it was filed, and link the FEC or LDA.gov record.
- **Context by median, not rank.** A member's figure may be shown beside the median for members of the same chamber in the same cycle (for senators, those up in the same election), never broken out by party. No percentiles, rankings, or "top" lists of recipients, donors, or lobbying organizations.
- **No dollars per bill.** A lobbying report states one income or expense total for everything it covers, not an amount for each bill. Report how many filings name a measure, by quarter, and link them. A filing's total appears only as reported (filers round to the nearest $10,000, or report less than $5,000), labeled as covering every issue in that filing.
- **No sides.** Lobbying reports don't say whether an organization supported or opposed a measure; never say or imply which side it took.
- **No cause.** Never say or suggest that money led to a vote, a sponsorship, or a position ("after receiving," "funded by," "bankrolled," "bought").

## Post rules (Bluesky bot)

### Which votes get posted

| Post | Skip (site only) |
| --- | --- |
| Passage of bills and joint/concurrent resolutions | Rules (H.Res. providing for consideration) |
| Nominations (confirmations) | Motions to recommit |
| Cloture | Motions to table, adjourn, or reconsider |
| Veto overrides | Quorum calls |
| Conference reports | Journal approval |
| Constitutional amendments | Amendments, unless agreed to on a major bill |
| Suspension votes that pass | Procedural motions generally |
| Resolutions expelling a member, whether agreed to or not | Other simple resolutions (H.Res., S.Res.) |
| Election of the Speaker, every ballot | |

**Exception: procedural motions that dispose of a measure are posted.** A motion to table, refer, or postpone that ends floor consideration of an impeachment resolution, a privileged resolution, or a bill gets posted, because it is effectively the decisive vote on that measure. Use the official question and measure title, e.g.:

```
House agrees to motion to refer H.Res. 1655, "Impeaching Peter Brian Hegseth, Secretary of Defense, for high crimes and misdemeanors"
211 Yea · 204 Nay · 18 Not Voting
D 0–203 · I 1–0 · R 210–1
Voted against party majority: Massie (R-KY-4)
```

Only a motion that is agreed to ends consideration; a rejected motion to table, refer, or postpone leaves the measure pending and is skipped.

Unsure? Default to **skip** on the bot; everything still appears on the site.

### Post template

```
{Chamber} {result verb} {official title or nominee + position}
{Yea} Yea · {Nay} Nay{ · Vice President voted {position} to break the tie}
D {Yea}–{Nay}{ · I {Yea}–{Nay}} · R {Yea}–{Nay}
Voted against party majority: {Name (P-ST)}, {Name (P-ST)}, …
{link}
```

- **Result verbs:** passes / fails / agrees to / rejects {resolution expelling a member} / agrees to motion to {table|refer} / rejects motion to {table|refer} / confirms / rejects / invokes cloture on / fails to invoke cloture on / overrides veto of / sustains veto of. Use the official result text when in doubt.
- **Party breakdown line:** Yea–Nay counts by party as of the vote date, parties in alphabetical order (D, I, R), the same order the site uses. Include I only when an independent voted Yea or Nay; independents are shown under I here, not under the party they caucus with.
- **Party-break line:** include only when 1 to 5 members voted against their party's majority, and list them all. When more than 5 did, omit the line; the party breakdown shows the split. Independents are grouped with the party they caucus with for this calculation, and the site's methodology page says so.
- **Length:** Bluesky posts max out at 300 characters. Truncate long titles with "…" before dropping the tally or link. A cut never leaves a small word (of, to, the, and, for, a, in, on, by, with, or) at the end of the title.

### Example (format only)

```
Senate confirms {Nominee} as {Position}
50 Yea · 50 Nay · Vice President voted Yea to break the tie
D 0–45 · I 0–2 · R 50–3
Voted against party majority: {Name (R-ME)}, {Name (R-AK)}, {Name (R-KY)}
yeasandnaysdata.com/votes/119/senate/{session}/{roll}/
```

### Election of the Speaker

Each ballot is its own recorded vote and its own post. Members vote for a person by name, so the tally is by candidate:

```
House elects {Name (P-ST-District)} as Speaker
{Candidate} {votes} · {Candidate} {votes} …{ · {n} Present}{ · {n} Not Voting}
D {Candidate} {votes} …
R {Candidate} {votes} …
{link}
```

- **No one elected:** the first line reads "House ballot for Speaker: no candidate receives a majority".
- **Outcome:** a candidate is elected with more than half of the votes cast for a person by name; Present and Not Voting don't count toward that total. The Clerk's result names the candidate with the most votes even when no one is elected, so never report it alone as the winner.
- **Names:** tallies use the Clerk's names, most votes first, ties in alphabetical order. The first line uses the official name with party, state and district, or the Clerk's name when it matches no member who voted.
- **Party lines:** one per party, in the order D, I, R, leaving out a party with no votes for a candidate. There is no party-break line. If the post runs long, drop all the party lines; the tally always stays whole.
- A ballot isn't posted when its tally is missing, doesn't match the Clerk's result, or is too long for a post even without the party lines.

### Laws and vetoes

When a measure with a recorded vote on the site becomes law or is vetoed, the bot posts that too, dated, since Congress.gov records the action days after it happens:

```
{Measure}, "{official title}" became Public Law {number} on {date}
{Measure}, "{official title}" became Public Law {number} over the President's veto on {date}
The President vetoed {Measure}, "{official title}" on {date}
{Measure}, "{official title}" was pocket vetoed on {date}
{link to the measure's latest roll call on the site}
```

- "became law" stands in for "became Public Law {number}" until Congress.gov lists the number; a private law reads "Private Law."
- No tally or party lines: the vote posts carry those. The title is shortened the same way when the post runs long.
- An action first seen more than 30 days after its date isn't posted.

### Corrections

When the official record of a posted vote changes its result or a count, the bot replies under its own post of that vote:

```
Correction to the official record of this vote, seen {date}
Result: {new result} (previously {old result})
{new tally} (previously {old tally})
{party breakdown, as the vote now stands}
{link to the vote page}
```

- The Result line appears only when the result changed. Results are the official result text; tallies follow the post template (Present and Not Voting only when nonzero).
- A change to members' positions alone, with the result and counts the same, gets no reply: the post's numbers still stand. The vote page shows every correction.
- Only a vote the bot posted gets a reply, once per correction. No reply for a Speaker ballot, or for a correction first seen more than 3 days ago.
- The original post is never deleted or edited.

### Notes

Each note written by hand for the site's notes page (a short week, a recess, a schedule change) is posted once, on the day it goes up:

```
{note text}
Source: {official source}
yeasandnaysdata.com/notes/
```

- The note's text as written for the site, which follows this guide: facts only, from an official source, which the notes page links.
- Notes the site writes from the floor schedule (a pro forma session, no more sittings this week) are not posted.
- A note first seen more than 2 days after its date isn't posted, and none goes out before the notes page shows it.

### Pinned post

The account has one pinned post, written by hand, that says what the account posts and where to find every vote. The same voice rules apply: facts only, no adjectives, no emoji or hashtags, no call to action. The posted text:

```
The House and Senate each take hundreds of recorded votes a year, and every member's yea or nay is on the record. This account posts the ones that decide something: bills, nominations, cloture, vetoes. The tally, the party split, and who broke from their party. Every vote is on yeasandnaysdata.com.
```

- It describes only what the bot does, as this guide sets out; keep it up to date when the post rules change.
- The example is the pin as written and posted by hand. It summarizes where posts state counts and results, so its wording is looser than the post rules. Don't copy its phrasing into post templates or page copy.
- Any other post written by hand goes through the site's notes page (see Notes), not straight to Bluesky.

### Pacing

- Post each vote once. Track the last posted vote ID per chamber, and each law or veto, correction and note posted, so nothing double-posts.
- During high-volume days (e.g., vote-a-ramas), post at most one vote every ~10 minutes, in order. Laws and vetoes, corrections and notes go out after the run's votes, at the same pace.
- If source data is later corrected, update the site. Do not delete or repost on Bluesky; when the correction changes a posted vote's result or counts, reply under the post (see Corrections).
