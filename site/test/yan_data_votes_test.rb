# Tests for _plugins/yan_data.rb: votes. Run all with `make sitetest`.

require_relative "yan_data_helper"

class ResultLabelTest < Minitest::Test
  JOHNSON = { "bioguide_id" => "J000299", "official_full_name" => "Mike Johnson", "party" => "R",
              "chamber" => "house", "state" => "LA", "district" => 4 }.freeze

  def speaker(id)
    { "question" => "Election of the Speaker", "result" => "Johnson (LA)", "result_bioguide_id" => id }
  end

  def test_a_speaker_election_names_the_member_with_the_most_votes
    assert_equal "Most votes: Mike Johnson (R-LA-4)", Yan.result_label(speaker("J000299"), { "J000299" => JOHNSON })
  end

  # No match in dbt, or a member missing from members.json: the Clerk's text.
  def test_an_unmatched_speaker_result_stays_as_recorded
    assert_equal "Johnson (LA)", Yan.result_label(speaker(nil), { "J000299" => JOHNSON })
    assert_equal "Johnson (LA)", Yan.result_label(speaker("J000299"))
  end

  def test_a_bare_house_result_is_tied_to_its_question
    assert_equal "Motion to Refer: Passed", Yan.result_label({ "question" => "On Motion to Refer", "result" => "Passed" })
    assert_equal "Nomination Confirmed", Yan.result_label({ "question" => "On the Nomination", "result" => "Nomination Confirmed" })
  end

  def test_an_at_large_or_senate_seat_is_the_state_alone
    wy = JOHNSON.merge("bioguide_id" => "W000001", "official_full_name" => "Wy Member", "state" => "WY", "district" => 0)
    ky = JOHNSON.merge("bioguide_id" => "K000001", "official_full_name" => "Ky Member", "chamber" => "senate", "state" => "KY",
                       "district" => nil)
    assert_equal "Most votes: Wy Member (R-WY)", Yan.result_label(speaker("W000001"), { "W000001" => wy })
    assert_equal "Most votes: Ky Member (R-KY)", Yan.result_label(speaker("K000001"), { "K000001" => ky })
  end

  # Senate results already name their subject, so they read as recorded.
  def test_a_senate_result_stays_as_recorded
    v = { "chamber" => "senate", "question" => "On the Cloture Motion", "result" => "Cloture Motion Agreed to" }
    assert_equal "Cloture Motion Agreed to", Yan.result_label(v, { "J000299" => JOHNSON })
  end
end

# The site build's re-check of CRS summary HTML (the build test above covers
# hostile tags and attributes end to end).
class SummaryHtmlTest < Minitest::Test
  def test_balanced_allowed_tags_pass_unchanged
    html = "<p>One <em>two</em><br>three</p><ol><li><b>a</b><sub>2</sub></li></ol>"
    assert_equal html, Yan.summary_html(html)
  end

  def test_tags_left_open_are_closed_at_the_end
    assert_equal "<ul><li>one</li></ul>", Yan.summary_html("<ul><li>one")
    assert_equal "<p>a <strong>b</strong></p>", Yan.summary_html("<p>a <strong>b")
  end

  def test_a_closing_tag_closes_the_tags_opened_inside_it
    assert_equal "<ul><li><em>one</em></li></ul><p>x</p>", Yan.summary_html("<ul><li><em>one</ul><p>x</p>")
  end

  def test_a_closing_tag_with_nothing_to_close_is_escaped
    assert_equal "a&lt;/p&gt;<ul>b</ul>&lt;/ul&gt;&lt;/br&gt;", Yan.summary_html("a</p><ul>b</ul></ul></br>")
  end

  # The pipeline writes tags in lower case, with nothing inside the brackets.
  def test_uppercase_or_spaced_tags_are_escaped
    assert_equal "&lt;P&gt;a&lt;/P&gt;", Yan.summary_html("<P>a</P>")
    assert_equal "&lt;p\n&gt;a&lt;/p &gt;", Yan.summary_html("<p\n>a</p >")
    assert_equal "&lt;\np&gt;", Yan.summary_html("<\np>")
  end

  def test_no_text_unless_a_string
    [nil, 1, ["<p>a</p>"], { "html" => "<p>a</p>" }].each { |html| assert_nil Yan.summary_html(html), html.inspect }
  end

  def test_no_text_unless_valid_utf8
    assert_nil Yan.summary_html("<p>a\xFF</p>")
  end
end

# Builds vote pages: one with every position, one Speaker election.
class VotePageTest < Minitest::Test
  include SiteBuild

  def member(id, state, district)
    { "bioguide_id" => id, "official_full_name" => "Member #{id}", "first_name" => "Member", "last_name" => id,
      "party" => "R", "caucus_party" => "R", "chamber" => "house", "state" => state, "district" => district,
      "is_current" => true, "is_voting_member" => true }
  end

  def vote(roll, question)
    { "vote_id" => "h119-1-000#{roll}", "congress" => 119, "chamber" => "house", "session" => 1,
      "roll_number" => roll, "vote_date" => "2025-01-03", "question" => question, "result" => "Passed" }
  end

  def doc(positions, totals)
    { "positions" => positions, "party_totals" => { "R" => totals }, "caucus_majority_position" => {},
      "against_party_majority" => [], "summary" => nil }
  end

  def pages
    @pages ||= build_site(
      [member("A000001", "AL", 1), member("A000002", "AL", 2), member("A000003", "AL", 3), member("A000004", "AL", 4), member("A000005", "ZZ", 1)],
      [[vote(1, "On Passage"), doc({ "A000001" => "Yea", "A000002" => "Present", "A000003" => "Not Voting",
                                     "A000004" => "Nay", "A000005" => "Yea" },
                                   { "yes" => 2, "no" => 1, "present" => 1, "not_voting" => 1 })],
       [vote(2, "Election of the Speaker").merge("result" => "Johnson", "result_bioguide_id" => "A000001"),
        doc({ "A000001" => "Johnson", "A000002" => "Johnson", "A000003" => "Not Voting" },
                                                { "other" => 2, "not_voting" => 1 })]]
    )
  end

  def test_every_position_is_on_the_party_grid_and_the_state_map
    html = pages.fetch("/votes/119/house/1/1/index.html")
    %w[yea present nv].each { |mark| assert_equal 1, html.scan(%(<g class="dot #{mark}")).size, mark }
    assert_includes html, '<g class="dot nay" fill="url(#hatch-R)">'
    assert_includes html, 'data-vmap data-src="/assets/maps/119.json" data-chamber="house"'
    # Nay stripes are fine lines: narrower than the gaps between them.
    assert_includes html, '<pattern id="hatch-R" width="5" height="5" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="2" height="5"/></pattern>'
    assert_includes html, '<rect class="bg" width="6" height="6"/><rect class="stripe" width="2.5" height="6"/>'
    # vote-map.js calls the zoom map-zoom.js defines, so it has to load second.
    assert_operator html.index("/assets/js/map-zoom.js"), :<, html.index("/assets/js/vote-map.js")
    assert_includes html, '<h2 id="state-h" class="section-h sm">By district</h2>'
    assert_includes assert_vote_toc_resolves(html), "the-vote"
    seats = JSON.parse(html[%r{<script type="application/json" data-seats>(.*?)</script>}m, 1])
    assert_equal({ "AL-1" => ["yea"], "AL-2" => ["present"], "AL-3" => ["nv"], "AL-4" => ["nay"] },
                 seats.transform_values { |s| s["marks"] })
    assert_includes html, %(<th scope="row">Alabama</th><td class="r">1</td><td class="r">1</td><td class="r">1</td><td class="r">1</td>)
    # A000005's state code isn't on the map.
    assert_includes html, "Not on the map: 1 member with no seat drawn on it, such as a delegate from the District of Columbia " \
                          "or a territory. See the table by state."
  end

  # A member who has since changed party, caucus and district shows as they
  # were, on the vote page and the member page.
  def test_a_vote_shows_members_party_and_seat_as_of_the_vote
    now = member("A000001", "AL", 7).merge("party" => "I", "caucus_party" => "D")
    then_seat = { "chamber" => "house", "state" => "AL", "district" => 1, "party" => "R", "caucus_party" => "R" }
    d = doc({ "A000001" => "Nay" }, { "no" => 1 }).merge(
      "members_as_of_vote" => { "A000001" => then_seat }, "caucus_majority_position" => { "R" => "yes", "D" => "no" },
      "against_party_majority" => [{ "bioguide_id" => "A000001", "position" => "Nay" }]
    )
    built = build_site([now], [[vote(1, "On Passage"), d]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes html, "R-AL-1"
    refute_includes html, "AL-7"
    seats = JSON.parse(html[%r{<script type="application/json" data-seats>(.*?)</script>}m, 1])
    assert_equal({ "AL-1" => "Alabama, 1st District: Member A000001 (R), Nay" }, seats.transform_values { |s| s["title"] })
    assert_includes html, "R majority voted Yea"
    assert_includes built.fetch("/members/A000001/index.html"), "R majority voted Yea"
  end

  # The home page shows a portrait for each member who voted against their party's
  # majority, so each entry carries the bioguide ID the portrait is keyed by and the
  # initials it falls back to.
  def test_against_entries_carry_the_bioguide_id_and_initials_for_the_portrait
    m = member("A000001", "AL", 1)
    d = doc({ "A000001" => "Nay" }, { "no" => 1 }).merge(
      "caucus_majority_position" => { "R" => "yes" },
      "against_party_majority" => [{ "bioguide_id" => "A000001", "position" => "Nay" }]
    )
    entry = Yan.vote_view(vote(1, "On Passage"), d, { "A000001" => m }).fetch("against").first
    assert_equal "A000001", entry["bioguide_id"]
    assert_equal "MA", entry["initials"]
  end

  def test_a_speaker_election_names_the_top_candidate_by_party_and_seat_as_of_the_vote
    now = member("A000001", "AL", 7).merge("party" => "I", "caucus_party" => "D")
    then_seat = { "chamber" => "house", "state" => "AL", "district" => 1, "party" => "R", "caucus_party" => "R" }
    v = vote(1, "Election of the Speaker").merge("result" => "Alpha", "result_bioguide_id" => "A000001")
    d = doc({ "A000001" => "Alpha" }, { "other" => 1 }).merge("members_as_of_vote" => { "A000001" => then_seat })
    html = build_site([now], [[v, d]]).fetch("/votes/119/house/1/1/index.html")
    assert_includes html, "Most votes: Member A000001 (R-AL-1)"
    refute_includes html, "AL-7"
  end

  # Another Congress's vote gets that Congress's map only when its file gives seats as of the vote.
  def test_another_congress_gets_its_own_map_with_seats_as_of_the_vote
    other = vote(1, "On Passage").merge("vote_id" => "h120-1-0001", "congress" => 120)
    d = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    page = ->(doc) { build_site([member("A000001", "AL", 1)], [[other, doc]]).fetch("/votes/120/house/1/1/index.html") }
    assert_includes page.call(d.merge("members_as_of_vote" => {})), 'data-src="/assets/maps/120.json"'
    refute_includes page.call(d), "data-vmap"
  end

  # A vote with no measure or vote title (a Speaker election) has the question
  # as its search result title once, not "question: question".
  def test_a_speaker_election_search_title_names_the_question_once
    assert_includes pages.fetch("/votes/119/house/1/2/index.html"),
                    'data-title="Election of the Speaker (House, Jan. 3, 2025)"'
  end

  # The Speaker election's vote page links the leadership explainer.
  def test_a_speaker_election_vote_page_links_the_leaders_explainer
    assert_includes pages.fetch("/votes/119/house/1/2/index.html"),
                    '<a class="link small" href="/how/leaders/" data-pagefind-ignore>How congressional leaders are chosen</a>'
  end

  # A definition with an explainer page links it from the vote page and About;
  # one without links only How votes work.
  def test_an_expulsion_vote_links_the_explainer
    expel = vote(1, "On Agreeing to the Resolution").merge("measure_title" => "Expelling Member A000001")
    built = build_site([member("A000001", "AL", 1)],
                       [[expel, doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    link = '<a class="link small" href="/how/expulsion/" data-pagefind-ignore>How expulsion works</a>'
    assert_includes built.fetch("/votes/119/house/1/1/index.html"), link
    refute_includes without_footer(built.fetch("/votes/119/house/1/2/index.html")), "/how/expulsion/"
    assert_includes built.fetch("/about/methodology/index.html"), '<a href="/how/expulsion/">How expulsion works</a>.'
    assert_includes built.fetch("/how/expulsion/index.html"), "<h1 class=\"vote-h\">How expulsion works</h1>"
  end

  # A vote on a measure links How a bill becomes law; a vote with no measure doesn't.
  def test_a_vote_on_a_measure_links_how_a_bill_becomes_law
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("bill_type" => "hr"), doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    link = '<a class="link small" href="/how/bills/" data-pagefind-ignore>How a bill becomes law</a>'
    assert_includes built.fetch("/votes/119/house/1/1/index.html"), link
    refute_includes without_footer(built.fetch("/votes/119/house/1/2/index.html")), "/how/bills/"
    assert_includes without_footer(built.fetch("/about/methodology/index.html")), '<a href="/how/bills/">How a bill becomes law</a>'
    assert_includes built.fetch("/how/bills/index.html"), "<h1 class=\"vote-h\">How a bill becomes law</h1>"
  end

  # The measure note renders in its own paragraph with a bold measure-term label
  # on passage and suspension votes of a bill, and nowhere on a recommit vote
  # of a bill or a vote with no measure.
  def test_measure_note_renders_in_its_own_labeled_paragraph
    yea = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("bill_type" => "hr"), yea],
                        [vote(2, "On Motion to Suspend the Rules and Pass").merge("bill_type" => "hres"), yea],
                        [vote(3, "On Motion to Recommit").merge("bill_type" => "hr"), yea],
                        [vote(4, "On the Nomination"), yea]])
    passage = built.fetch("/votes/119/house/1/1/index.html")
    assert_match(%r{<p class="procedure-measure"><strong>Bill:</strong> Bills become law.*?</p>}, passage)
    # The note's "override" opens the Veto override definition (Yan.gloss).
    assert_includes passage, %(popovertarget="gloss-veto_override">override</button>)
    suspend = built.fetch("/votes/119/house/1/2/index.html")
    assert_match(%r{<p class="procedure-measure"><strong>[^<]+:</strong> Simple resolutions[^<]*</p>}, suspend)
    [3, 4].each do |n|
      refute_includes built.fetch("/votes/119/house/1/#{n}/index.html"), "procedure-measure"
    end
  end

  # A vote page labels its kind of vote (not "About this vote", since the text
  # is the general definition) and links that kind's own dictionary page; the dictionary
  # page has every entry as an anchor, each linking its term page; About and
  # the 404 page link the dictionary.
  def test_a_vote_links_its_dictionary_entry
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Motion to Table"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    assert_includes built.fetch("/votes/119/house/1/1/index.html"),
                    %(<a class="link small" href="/how/dictionary/table/" aria-label="What's this? Motion to table, dictionary entry" data-pagefind-ignore>What's this?</a>)
    vote_page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes vote_page, '<span class="kicker soft">Kind of vote</span>'
    assert_includes vote_page, '<span class="procedure-term">Motion to table</span>'
    refute_includes vote_page, "About this vote"
    assert_includes built.fetch("/how/dictionary/table/index.html"), '<h1 class="vote-h">Motion to table</h1>'
    page = built.fetch("/how/dictionary/index.html")
    ids = page.scan(/<dt id="([^"]*)">/).flatten
    assert_equal Yan.dictionary(ProcedureTest::PROCEDURES).map { |e| e["key"] }, ids
    assert_includes page, '<dt id="filibuster"><a href="/how/dictionary/filibuster/">Filibuster (Senate)</a></dt>'
    assert_includes page, 'See also: <a href="#cloture">Cloture (Senate)</a>.</dd>'
    assert_includes page, '<a href="/how/expulsion/">How expulsion works</a>.'
    page[%r{<dl>.*</dl>}m].scan(/href="#([^"]*)"/).flatten.each { |id| assert_includes ids, id }
    assert_includes built.fetch("/about/methodology/index.html"), '<a href="/how/dictionary/">dictionary of floor terms</a>'
    assert_includes without_footer(built.fetch("/404.html")), 'href="/how/dictionary/"'
    # The 404 page lists the explainers, not the /how/ hub itself.
    refute_includes built.fetch("/404.html")[%r{<h2>How things work</h2>.*?</ul>}m], 'href="/how/"'
  end

  def path_doc
    doc({ "A000001" => "Yea" }, { "yes" => 1 }).merge("path" => { "track" => "law", "steps" => [
      { "key" => "introduced", "label" => "Introduced", "status" => "done", "date" => "2025-01-03",
        "anchor" => "introduced", "current" => false },
      { "key" => "passed_house", "label" => "Passed House", "status" => "done", "date" => "2025-02-01",
        "anchor" => "first-chamber", "current" => true },
      { "key" => "differences", "label" => "Differences resolved", "status" => "skipped", "date" => nil,
        "anchor" => "differences", "current" => false },
      { "key" => "became_law", "label" => "Became law", "status" => "upcoming", "date" => nil,
        "anchor" => "president", "current" => false },
    ] })
  end

  # The path lists each step with its date or status, marks the step this vote was
  # taken at, and links each step to its part of How a bill becomes law.
  def test_a_vote_on_a_measure_shows_its_path
    v = vote(1, "On Passage").merge("bill_type" => "hr", "measure_number" => "H R 1", "measure_label" => "H.R. 1")
    built = build_site([member("A000001", "AL", 1)],
                       [[v, path_doc], [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes html, '<h2 id="path-h" class="section-h sm">Path of H.R. 1</h2>'
    assert_includes html, '<li class="step done current" aria-current="step">'
    assert_match %r{<span class="kicker">This vote was taken here</span>\s+<a class="link" href="/how/bills/#first-chamber">Passed House</a>}, html
    assert_includes html, "Feb. 1, 2025"
    assert_includes html, "Not needed"
    assert_includes html, '<span class="visually-hidden">Not reached</span>'
    refute_includes built.fetch("/votes/119/house/1/2/index.html"), 'id="path-h"'
  end

  # Under the heading, the "On this page" row (as on member pages), then groups:
  # the vote (tally, By party, the map), who voted how, the measure (its path
  # first) and contact and sources, each group linked from the row; a vote on no
  # measure has no path and no measure group.
  def test_a_vote_page_groups_its_sections_and_lists_them
    v = vote(1, "On Passage").merge("bill_type" => "hr", "measure_number" => "H R 1", "measure_label" => "H.R. 1",
                                    "source_url" => "https://clerk.house.gov/evs/2025/roll001.xml")
    built = build_site([member("A000001", "AL", 1)],
                       [[v, path_doc], [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    order = ['class="vote-head"', 'class="jumpnav small"', 'id="part-vote-h"', 'id="tally-h"', 'id="party-h"',
             'id="state-h"', 'id="part-members-h"', 'id="roll-h"', 'id="part-measure-h"', 'id="path-h"',
             'id="summary-h"', 'id="part-contact-h"', 'id="write-h"', 'id="sources-h"']
    positions = order.map { |s| html.index(s) }
    refute_includes positions, nil
    assert_equal positions.sort, positions
    assert_equal %w[the-vote who-voted measure contact], assert_vote_toc_resolves(html)
    toc = html[%r{<nav class="jumpnav small"[^>]*>(.*?)</nav>}m, 1]
    assert_includes toc, %(<li><a href="#measure">H.R. 1</a></li>)
    assert_includes toc, %(<li><a href="#contact">Contact and sources</a></li>)
    assert_includes html, %(<script src="/assets/js/jumpnav.js" defer></script>)
    # The row is the page's one "On this page"; the side column is gone.
    assert_equal 1, html.scan(%(aria-label="On this page")).size

    assert_includes html, %(<div id="contact" class="group stack" role="group" aria-labelledby="part-contact-h">)

    other = built.fetch("/votes/119/house/1/2/index.html")
    refute_includes other, "part-measure-h"
    assert_equal %w[the-vote who-voted contact], assert_vote_toc_resolves(other)
    assert_includes other, 'id="part-members-h"'
    # No sources: the group holds only the letter, which needs JS, so it and its link do too.
    assert_includes other, %(<div id="contact" class="group stack js-only" role="group" aria-labelledby="part-contact-h">)
    assert_includes other, %(<li class="js-only"><a href="#contact">Contact and sources</a></li>)
  end

  # A vote whose measure has a path but no summary, other roll calls or policy area
  # has a measure group holding the path alone.
  def test_a_path_alone_makes_a_measure_group
    v = vote(1, "On Passage").merge("measure_number" => "H R 1", "measure_label" => "H.R. 1")
    html = build_site([member("A000001", "AL", 1)], [[v, path_doc]]).fetch("/votes/119/house/1/1/index.html")
    group = html[%r{<p id="part-measure-h" class="group-h">The measure: H.R. 1</p>(.*?)\n  </div>}m, 1]
    refute_nil group
    assert_includes group, 'id="path-h"'
    refute_includes group, 'id="summary-h"'
    assert_equal %w[the-vote who-voted measure contact], assert_vote_toc_resolves(html)
  end

  # A House vote on a renamed bill shows the floor schedule's name under the heading.
  def test_a_vote_page_shows_the_floor_schedule_name
    listed = { "measure" => "Senate amendment to H.R. 1", "title" => "New Name Act", "week_date" => "2025-01-03" }
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Motion to Concur in the Senate Amendment"),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 }).merge("floor_schedule_name" => listed)],
                        [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    assert_includes built.fetch("/votes/119/house/1/1/index.html"),
                    '<p class="soft">Listed on the House floor schedule as Senate amendment to H.R. 1: New Name Act.</p>'
    refute_includes built.fetch("/votes/119/house/1/2/index.html"), "Listed on the House floor schedule"
  end

  def measure_vote(id, chamber, date, roll, extra = {})
    { "vote_id" => id, "congress" => 119, "chamber" => chamber, "session" => 1, "roll_number" => roll,
      "vote_date" => date, "question" => "Q#{roll}", "result" => "Passed", "url" => "/#{id}/" }.merge(extra)
  end

  def party_view(parties)
    { "by_party" => parties.map { |p, yes, no| { "party" => p, "yes" => yes, "no" => no } } }
  end

  # Votes group by bill (Congress, type, number) or by nomination (PN
  # number), across chambers; a measure with one roll call, and votes on no
  # measure, get no table. Rows run by date, then chamber and roll number.
  def test_measure_votes_group_by_measure_in_date_and_roll_order
    hr1 = { "bill_type" => "hr", "bill_number" => "1" }
    votes = [
      measure_vote("s119-1-0009", "senate", "2025-03-01", 9, hr1),
      measure_vote("h119-1-0005", "house", "2025-02-01", 5, hr1.merge("amendment_number" => "18")),
      measure_vote("h119-1-0003", "house", "2025-02-01", 3, hr1),
      measure_vote("h120-1-0001", "house", "2027-02-01", 1, hr1.merge("congress" => 120)),
      measure_vote("h119-1-0006", "house", "2025-02-02", 6, { "bill_type" => "hres", "bill_number" => "1" }),
      measure_vote("s119-1-0002", "senate", "2025-01-10", 2, { "measure_number" => "PN11-22", "amendment_number" => "S.Amdt. 9" }),
      measure_vote("s119-1-0001", "senate", "2025-01-09", 1, { "measure_number" => "PN11-22" }),
      measure_vote("h119-1-0007", "house", "2025-02-03", 7, { "measure_number" => "QUORUM" }),
      measure_vote("h119-1-0008", "house", "2025-02-03", 8, { "measure_number" => "QUORUM" }),
    ]
    views = {
      "s119-1-0009" => party_view([["D", 40, 5], ["I", 0, 2], ["R", 50, 0]]),
      "h119-1-0005" => party_view([["D", 200, 10], ["I", 0, 0], ["R", 3, 210]]),
      "h119-1-0003" => party_view([["D", 1, 2], ["R", 3, 4]]),
    }
    groups = Yan.measure_votes(votes, views)
    assert_equal %w[h119-1-0003 h119-1-0005 s119-1-0009 s119-1-0001 s119-1-0002].sort, groups.keys.sort
    bill = groups["s119-1-0009"]
    assert_same bill, groups["h119-1-0003"]
    assert_equal %w[h119-1-0003 h119-1-0005 s119-1-0009], bill["rows"].map { |r| r["vote_id"] }
    assert_equal [2, 1], [bill["house"], bill["senate"]]
    assert_equal({ "vote_id" => "h119-1-0005", "url" => "/h119-1-0005/", "date" => "2025-02-01", "chamber" => "House",
                   "question" => "Q5", "amendment" => "Amendment 18", "result" => "Passed", "tie" => nil,
                   "split" => "D 200–10 · R 3–210" }, bill["rows"][1])
    # I shows when an independent voted Yea or Nay.
    assert_equal "D 40–5 · I 0–2 · R 50–0", bill["rows"][2]["split"]
    nomination = groups["s119-1-0001"]
    assert_equal %w[s119-1-0001 s119-1-0002], nomination["rows"].map { |r| r["vote_id"] }
    assert_equal ["S.Amdt. 9", ""], nomination["rows"].reverse.map { |r| r["amendment"].to_s }
  end

  # Each vote page on a measure with several roll calls lists them all, its own
  # marked and the others linked; a measure with more than 10 collapses them.
  def test_a_vote_page_lists_the_roll_calls_on_its_measure
    on_hr = ->(roll, extra = {}) {
      vote(roll, "On Question #{roll}").merge("vote_id" => "h119-1-#{format("%04d", roll)}", "bill_type" => "hr",
                                               "bill_number" => "1", "measure_label" => "H.R. 1").merge(extra)
    }
    yea = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    tied = { "tie_breaker_by" => "Vice President", "tie_breaker_vote" => "Yea" }
    built = build_site([member("A000001", "AL", 1)],
                       [[on_hr[1], yea], [on_hr[2, { "amendment_number" => "7" }.merge(tied)], yea], [vote(3, "On Passage"), yea]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes html, '<h2 id="measure-votes-h" class="section-h sm">Roll calls on H.R. 1</h2>'
    assert_includes assert_vote_toc_resolves(html), "measure"
    assert_includes html, "2 roll calls, procedural votes included: 2 in the House."
    assert_match %r{<tr class="current" aria-current="page">\s*<td class="nums date">Jan\. 3, 2025 <span class="small soft">House</span></td>\s*<td class="question"><span class="kicker">This vote</span> On Question 1</td>}, html
    assert_includes html, '<a class="headline-link" href="/votes/119/house/1/2/">On Question 2</a> <span class="soft">(Amendment 7)</span>'
    assert_includes html, '<td class="nums split">R 1–0</td>'
    # The party split leaves out a tie-breaking vote, so the row names it.
    assert_includes html, '<td>Passed <span class="small soft tie">The Vice President voted Yea to break the tie.</span></td>'
    assert_equal 1, html.scan("to break the tie.</span>").size
    refute_includes html, "Show all 2"
    refute_includes built.fetch("/votes/119/house/1/3/index.html"), "measure-votes-h"

    # Ten rows show as they are; eleven collapse.
    ten = build_site([member("A000001", "AL", 1)], (1..10).map { |r| [on_hr[r], yea] })
    refute_includes ten.fetch("/votes/119/house/1/10/index.html"), '<summary class="small">Show all'
    many = build_site([member("A000001", "AL", 1)], (1..11).map { |r| [on_hr[r], yea] })
    assert_includes many.fetch("/votes/119/house/1/11/index.html"), '<summary class="small">Show all 11</summary>'
  end

  # With 12 roll calls on a measure, a vote page shows its own row and two on
  # each side (fewer at either end), and "Show all" holds all 12 rows, so the
  # window's rows are rendered twice: once in the window, once in the full list.
  def test_a_vote_page_on_a_measure_with_many_roll_calls_shows_a_window_and_all_rows
    on_hr = ->(roll) {
      vote(roll, "On Question #{roll}").merge("vote_id" => "h119-1-#{format("%04d", roll)}", "bill_type" => "hr",
                                               "bill_number" => "1", "measure_label" => "H.R. 1")
    }
    yea = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    built = build_site([member("A000001", "AL", 1)], (1..12).map { |r| [on_hr[r], yea] })
    # Roll calls shown in the window (before the "Show all" list) and in the full list.
    rolls = lambda do |html|
      window, full = html[%r{<section class="section" aria-labelledby="measure-votes-h".*?</section>}m].split('<details class="crs">')
      [window, full].map { |part| part.scan(/On Question (\d+)/).flatten.map(&:to_i).uniq }
    end
    { 1 => [1, 2, 3], 6 => [4, 5, 6, 7, 8], 12 => [10, 11, 12] }.each do |roll, expected|
      html = built.fetch("/votes/119/house/1/#{roll}/index.html")
      window, full = rolls.call(html)
      assert_equal expected, window, "window on roll #{roll}"
      assert_equal (1..12).to_a, full, "full list on roll #{roll}"
      assert_includes html, '<summary class="small">Show all 12</summary>'
      section = html[%r{<section class="section" aria-labelledby="measure-votes-h".*?</section>}m]
      assert_equal 1, section.scan('aria-current="page"').size, "only the window marks the current row"
      assert_equal 2, section.scan(%r{<span class="kicker">This vote</span>}).size, "the current row shows in both lists"
    end
  end

  def test_the_path_view_keeps_only_known_statuses_anchors_and_dates
    path = { "steps" => [
      { "label" => "A", "status" => "done", "date" => "2025-13-99x", "anchor" => "elsewhere", "current" => "yes" },
      { "label" => "B", "status" => "unknown" },
      { "label" => 5, "status" => "done" },
    ] }
    assert_equal [{ "label" => "A", "status" => "done", "current" => false, "date" => nil, "anchor" => nil,
                    "method" => nil }],
                 Yan.bill_path_view(path)
    assert_nil Yan.bill_path_view({ "steps" => [{ "label" => "B", "status" => "unknown" }] })
    assert_nil Yan.bill_path_view(nil)
    assert_nil Yan.bill_path_view({ "steps" => [] })
  end

  # Every senator has a state, so on a Senate vote only one with no state on
  # record is off the map, and the table by state can't list them either.
  def test_a_senate_vote_names_senators_with_no_state_on_record
    senator = ->(id, state) { member(id, state, nil).merge("chamber" => "senate") }
    senate_vote = ->(roll) { vote(roll, "On Passage").merge("vote_id" => "s119-1-000#{roll}", "chamber" => "senate") }
    built = build_site([senator["S000001", "AL"], senator["S000002", "ZZ"], senator["S000003", "ZZ"]],
                       [[senate_vote[1], doc({ "S000001" => "Yea", "S000002" => "Nay" }, { "yes" => 1, "no" => 1 })],
                        [senate_vote[2], doc({ "S000001" => "Yea", "S000002" => "Nay", "S000003" => "Nay" },
                                             { "yes" => 1, "no" => 2 })]])
    one = built.fetch("/votes/119/senate/1/1/index.html")
    assert_includes one, 'data-chamber="senate"'
    assert_includes one, '<h2 id="state-h" class="section-h sm">By state</h2>'
    assert_includes one, "Not on the map: 1 senator with no state on record. District and state lines"
    refute_includes one, "such as a delegate"
    assert_includes built.fetch("/votes/119/senate/1/2/index.html"), "Not on the map: 2 senators with no state on record."
  end

  # The built site's meta is the 119th Congress. A 120th vote has shapes but its
  # members' districts aren't known; a 99th vote has no shapes at all.
  def test_map_only_for_votes_in_the_member_datas_congress_with_shapes
    built = build_site([member("A000001", "AL", 1)],
                       [99, 120].map { |c| [vote(1, "On Passage").merge("congress" => c), doc({ "A000001" => "Yea" }, { "yes" => 1 })] })
    %w[99 120].each do |c|
      html = built.fetch("/votes/#{c}/house/1/1/index.html")
      # With no map to draw districts, the House heading names the table.
      assert_includes html, '<h2 id="state-h" class="section-h sm">By state</h2>', c
      refute_includes html, "data-vmap", c
    end
  end

  # A Congress with no map files yet (no site/_maps or assets/maps file for it):
  # the site still builds, /find/ says so and keeps the name search, and its
  # votes show the by-state table without a map.
  def test_a_congress_with_no_map_still_builds
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("vote_id" => "h121-1-0001", "congress" => 121),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 })]],
                       congress: 121)
    find = built.fetch("/find/index.html")
    assert_includes find, "The district map for this Congress isn't available yet."
    assert_includes find, 'action="/members/"'
    %w[data-dmap data-zip map-zoom.js district-map.js].each { |s| refute_includes find, s }
    html = built.fetch("/votes/121/house/1/1/index.html")
    assert_includes html, '<h2 id="state-h" class="section-h sm">By state</h2>'
    %w[data-vmap map-zoom.js vote-map.js].each { |s| refute_includes html, s }
  end

  # The House's records don't give the share, so for both chambers it comes from required_share.
  def test_the_tally_note_gives_the_yeas_needed_and_the_share
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Motion to Suspend the Rules and Pass").merge("required_share" => "2/3", "yeas_needed" => 1,
                                                                             "yea_count" => 1, "nay_count" => 0),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage").merge("required_share" => "3/5"), doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(3, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    assert_includes built.fetch("/votes/119/house/1/1/index.html"), "1 members recorded. 1 needed to carry, two-thirds of those voting."
    assert_includes built.fetch("/votes/119/house/1/2/index.html"), "1 members recorded. Needed to carry: three-fifths of senators."
    three = built.fetch("/votes/119/house/1/3/index.html")
    assert_includes three, "1 members recorded."
    refute_includes three, "needed"
  end

  # The flag comes from the votes model (no_votes_against); the vote page adds it to the
  # result line and /votes/ marks each row for its "No votes against" tab.
  def test_a_vote_with_no_votes_against_says_so_and_can_be_filtered
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("yea_count" => 1, "nay_count" => 0, "no_votes_against" => true),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage").merge("yea_count" => 0, "nay_count" => 1, "no_votes_against" => false),
                         doc({ "A000001" => "Nay" }, { "no" => 1 })]])
    assert_match %r{<span class="kicker result">[^<]+ · No votes against</span>}, built.fetch("/votes/119/house/1/1/index.html")
    refute_includes built.fetch("/votes/119/house/1/2/index.html"), "No votes against"
    list = built.fetch("/votes/index.html")
    assert_equal 1, list.scan('data-against="none"').size
    assert_equal 1, list.scan('data-against="some"').size
    assert_includes list, '<button type="button" data-tab="against" data-value="none" aria-pressed="false">No votes against</button>'
  end

  def test_no_grids_for_a_speaker_election
    html = pages.fetch("/votes/119/house/1/2/index.html")
    refute_includes html, "grid-chart"
    refute_includes html, "By state"
    assert_includes html, '<span class="kicker result">Most votes: Member A000001 (R-AL-1)</span>'
  end

  # Who made the motion, or offered the amendment (yan.export.movers): the member's name and
  # seat as of the vote, the Clerk's floor proceedings for the motion's day, and the explainer.
  def test_a_house_vote_names_who_made_the_motion_and_who_offered_the_amendment
    then_seat = { "chamber" => "house", "state" => "AL", "district" => 1, "party" => "R", "caucus_party" => "R" }
    d = doc({ "A000001" => "Yea", "A000002" => "Nay" }, { "yes" => 1, "no" => 1 }).merge(
      "members_as_of_vote" => { "A000001" => then_seat },
      "motion_by" => { "bioguide_id" => "A000001", "motion" => "suspend", "day" => "2025-11-19" },
      "amendment_by" => { "bioguide_id" => "A000002" }
    )
    html = build_site([member("A000001", "AL", 7), member("A000002", "TX", 21)],
                      [[vote(1, "On Motion to Suspend the Rules and Pass"), d]]).fetch("/votes/119/house/1/1/index.html")
    assert_includes html, 'Motion made on the floor by <a class="link" href="/members/A000001/">Member A000001</a> (R-AL-1), ' \
                          'as recorded in the Clerk\'s <a class="link" href="https://clerk.house.gov/floor/20251119.xml">floor ' \
                          'proceedings</a>. <a class="link small" href="/how/motions/" data-pagefind-ignore>Who makes a motion</a>'
    assert_includes html, 'Amendment offered by <a class="link" href="/members/A000002/">Member A000002</a> (R-TX-21), ' \
                          "as the Clerk's roll call records it."
  end

  # A Senate amendment's sponsor (from Congress.gov), linked to the amendment's page there; an
  # amendment number that isn't one gives no link.
  def test_a_senate_amendment_vote_names_its_sponsor_from_congress_gov
    senator = member("S000001", "FL", nil).merge("chamber" => "senate")
    senate_vote = lambda do |roll, number|
      vote(roll, "On the Amendment").merge("vote_id" => "s119-1-000#{roll}", "chamber" => "senate",
                                           "amendment_number" => number)
    end
    d = doc({ "S000001" => "Yea" }, { "yes" => 1 }).merge("amendment_by" => { "bioguide_id" => "S000001" })
    built = build_site([senator], [[senate_vote.call(1, "S.Amdt. 2963"), d],
                                   [senate_vote.call(2, "S.Amdt. 1\"><script>"), d]])
    html = built.fetch("/votes/119/senate/1/1/index.html")
    assert_includes html, 'Amendment offered by <a class="link" href="/members/S000001/">Member S000001</a> (R-FL), ' \
                          'as <a class="link" href="https://www.congress.gov/amendment/119th-congress/senate-amendment/2963">' \
                          "Congress.gov</a> records it."
    refute_includes html, "Clerk's roll call"
    html = built.fetch("/votes/119/senate/1/2/index.html")
    assert_includes html, "(R-FL), as Congress.gov records it."
    refute_includes html, "senate-amendment/1"
  end

  def test_senate_amendment_url
    senate = { "chamber" => "senate", "congress" => 119 }
    assert_equal "https://www.congress.gov/amendment/119th-congress/senate-amendment/12",
                 Yan.senate_amendment_url(senate.merge("amendment_number" => "S.Amdt. 12"))
    [senate.merge("amendment_number" => "H.Amdt. 12"), senate.merge("amendment_number" => "S.Amdt. 12 "),
     senate.merge("amendment_number" => nil), senate.merge("amendment_number" => "S.Amdt. 12", "congress" => "119"),
     senate.merge("amendment_number" => "S.Amdt. 12", "chamber" => "house")].each do |v|
      assert_nil Yan.senate_amendment_url(v), v.inspect
    end
  end

  # No one is named for a vote file without them, or naming a member not in the data, and a
  # day that isn't a date gives no link.
  def test_no_mover_line_without_a_known_member_and_no_link_without_a_date
    plain = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    unknown = plain.merge("motion_by" => { "bioguide_id" => "Z999999", "motion" => "table", "day" => "2025-11-19" },
                          "amendment_by" => { "bioguide_id" => "Z999999" })
    odd_day = plain.merge("motion_by" => { "bioguide_id" => "A000001", "motion" => "table",
                                           "day" => "javascript:alert(1)" })
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage"), plain], [vote(2, "On Motion to Table"), unknown],
                        [vote(3, "On Motion to Table"), odd_day]])
    %w[1 2].each do |roll|
      html = built.fetch("/votes/119/house/1/#{roll}/index.html")
      refute_includes html, "Motion made on the floor"
      refute_includes html, "Amendment offered by"
    end
    html = built.fetch("/votes/119/house/1/3/index.html")
    assert_includes html, "Motion made on the floor by"
    refute_includes html, "javascript:"
    refute_includes html, "floor proceedings</a>"
  end
end

# Corrections to a vote's official record (yan.export.corrections) on its page.
class CorrectionsTest < Minitest::Test
  include SiteBuild

  MEMBER = EscapingTest::MEMBER
  CORRECTION = {
    "seen_on" => "2026-11-28",
    "fields" => { "nay_count" => [0, 1], "result" => ["Failed", "Passed"] },
    "positions" => { "Z000001" => ["Aye", "No"], "Z000009" => [nil, "No"] }
  }.freeze

  def test_view_labels_fields_in_tally_order_and_words_and_names_members
    by_id = { "Z000001" => MEMBER }
    view = Yan.corrections_view({ "corrections" => [CORRECTION] }, by_id, { "yes" => "Aye", "no" => "No" })
    assert_equal [{
      "seen_on" => "2026-11-28",
      "fields" => [{ "label" => "Result", "old" => "Failed", "new" => "Passed" },
                   { "label" => "No", "old" => "0", "new" => "1" }],
      "members" => [
        { "name" => MEMBER["official_full_name"], "url" => "/members/Z000001/", "code" => "R-AL-4",
          "old" => "Aye", "new" => "No" },
        # Not in the member data: last, the ID standing in for the name, no link.
        { "name" => "Z000009", "url" => nil, "code" => nil, "old" => "Not listed", "new" => "No" }
      ]
    }], view
    # Files from before corrections were kept.
    assert_equal [], Yan.corrections_view({}, by_id, {})
  end

  def test_a_corrected_vote_says_so_and_lists_the_changes
    plain = EscapingTest::VOTE.merge("vote_id" => "h119-1-0002", "roll_number" => 2)
    corrected = EscapingTest::DOC.merge("corrections" => [CORRECTION])
    built = build_site([MEMBER], [[EscapingTest::VOTE, corrected], [plain, EscapingTest::DOC.merge("corrections" => [])]])
    page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes page, %(<a class="link" href="#corrections">Corrected</a>)
    assert_includes page, %(<h3 class="kicker soft">Seen Nov. 28, 2026</h3>)
    assert_includes page, %(<li><span class="what">Result</span><span class="small soft nums">Failed → <strong>Passed</strong></span></li>)
    assert_includes page, %(<span class="small soft nums">Aye → <strong>No</strong></span>)
    assert_includes page, %(<li><span class="what">Z000009</span><span class="small soft nums">Not listed → <strong>No</strong></span></li>)
    # The corrections section comes before the official sources it points readers to.
    assert_operator page.index('id="corrections"'), :<, page.index('id="sources-h"')
    assert_includes assert_vote_toc_resolves(page), "the-vote"
    plain_page = built.fetch("/votes/119/house/1/2/index.html")
    refute_includes plain_page, 'id="corrections"'
    refute_includes plain_page, 'href="#corrections"'
  end

  def test_record_list_is_newest_first_and_says_what_changed_in_general_terms
    votes = { "h119-1-0001" => EscapingTest::VOTE.merge("url" => "/votes/119/house/1/1/") }
    entries = [
      CORRECTION.merge("vote_id" => "h119-1-0001"),
      { "vote_id" => "h119-1-0001", "seen_on" => "2026-11-29", "fields" => {}, "positions" => { "Z000001" => %w[Aye No] } },
      # A vote no longer in votes.json: named by ID, no link.
      { "vote_id" => "s119-1-0009", "seen_on" => "2026-11-28", "fields" => { "yea_count" => [50, 51] }, "positions" => {} }
    ]
    assert_equal [
      { "seen_on" => "2026-11-29", "vote" => "House roll call 1, Jan. 3, 2025", "url" => "/votes/119/house/1/1/#corrections",
        "what" => "1 member's position" },
      # Same day: the later entry in the log first.
      { "seen_on" => "2026-11-28", "vote" => "s119-1-0009", "url" => nil, "what" => "Counts" },
      { "seen_on" => "2026-11-28", "vote" => "House roll call 1, Jan. 3, 2025", "url" => "/votes/119/house/1/1/#corrections",
        "what" => "Result, counts, 2 members' positions" }
    ], Yan.record_corrections(entries, votes)
    # Before the pipeline first exports the log.
    assert_equal [], Yan.record_corrections(nil, votes)
  end

  def test_corrections_page_lists_record_changes_and_says_when_a_list_is_empty
    built = build_site([MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       corrections: [CORRECTION.merge("vote_id" => "h119-1-0001")])
    page = without_footer(built.fetch("/corrections/index.html"))
    assert_includes page, %(<li><strong>Nov. 28, 2026</strong>: <a href="/votes/119/house/1/1/#corrections">House roll call 1, Jan. 3, 2025</a>. Result, counts, 2 members&#39; positions changed.</li>)
    # _data/corrections.yml starts empty.
    assert_includes page, "No errors have been corrected so far."
    refute_includes page, "No changes to the official record"
    assert_includes without_footer(built.fetch("/about/methodology/index.html")), %(<a href="/corrections/">Corrections</a>)
    assert_includes built.fetch("/index.html")[%r{<footer.*</footer>}m], %(<a href="/corrections/">Corrections</a>)

    empty = without_footer(build_site([MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/corrections/index.html"))
    assert_includes empty, "No changes to the official record have been seen so far."
  end

  def test_member_page_says_the_record_gives_no_reason_for_a_missed_vote
    member = MEMBER.merge(MemberCongressesTest::STATS_119)
    html = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/members/Z000001/index.html")
    assert_includes html, %(The official record does not give a reason for a missed vote. <a class="link" href="/how/missed-votes/">How missed votes work</a>)
  end
end

class ClipNominationsTest < Minitest::Test
  include Yan::Filters

  def test_a_long_en_bloc_list_keeps_the_first_three_and_counts_the_rest
    q = "On the Nomination " + (1..10).map { |i| "PN#{i}-#{i}" }.join(" and ")
    assert_equal "On the Nomination PN1-1 and PN2-2 and PN3-3 and 7 more nominations", clip_nominations(q)
  end

  def test_four_numbers_stay_and_five_are_clipped
    four = "On the Nomination PN1-1 and PN2-2 and PN3-3 and PN4-4"
    assert_equal four, clip_nominations(four)
    assert_equal "On the Nomination PN1-1 and PN2-2 and PN3-3 and 2 more nominations", clip_nominations("#{four} and PN5-5")
  end

  def test_text_after_the_list_is_kept
    assert_equal "On the Nomination PN1-1 and PN2-2 and PN3-3 and 2 more nominations (x)",
                 clip_nominations("On the Nomination PN1-1 and PN2-2 and PN3-3 and PN4-4 and PN5-5 (x)")
  end

  def test_a_short_list_and_other_questions_are_unchanged
    short = "On the Nomination PN1-1 and PN2-2 and PN3-3 and PN4-4"
    assert_equal short, clip_nominations(short)
    assert_equal "On the Nomination PN937-3", clip_nominations("On the Nomination PN937-3")
    assert_equal "On Passage", clip_nominations("On Passage")
    assert_equal "", clip_nominations(nil)
  end
end
