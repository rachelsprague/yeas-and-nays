# Tests for _plugins/yan_data.rb: home. Run all with `make sitetest`.

require_relative "yan_data_helper"

class ActivityListTest < Minitest::Test
  include SiteBuild

  def test_kind_counts_in_kind_order_skipping_none
    assert_equal "passage:4,procedural:5", Yan.kind_counts(Hash.new(0).merge("procedural" => 5, "passage" => 4))
    assert_equal "", Yan.kind_counts(Hash.new(0))
  end

  def test_each_vote_carries_its_filters_and_display_text
    v = { "url" => "/votes/119/senate/2/262/", "chamber" => "senate", "vote_date" => "2026-11-15", "roll_number" => 262,
          "question" => "On the Cloture Motion PN1181-7", "measure_label" => "PN1181-7", "bill_type" => nil,
          "measure_number" => "PN1181-7", "vote_title" => "Anna St. John, to be Judge", "result_label" => "Cloture Motion Agreed to",
          "policy_area" => nil, "procedure" => { "key" => "cloture" } }
    assert_equal [{ "u" => "/votes/119/senate/2/262/", "c" => "senate", "w" => "2026-11-09", "a" => "Nominations",
                    "k" => "procedural", "d" => "Nov. 15, 2026", "r" => 262, "q" => "On the Cloture Motion PN1181-7",
                    "t" => "Anna St. John, to be Judge", "s" => "Cloture Motion Agreed to" }], Yan.activity_votes([v])
    # The measure is added to the question when the question doesn't name it; no area before the export has one.
    h = v.merge("question" => "On Passage", "measure_label" => "H.R. 1", "bill_type" => "hr", "measure_title" => "A bill")
    h.delete("policy_area")
    row = Yan.activity_votes([h]).first
    assert_equal ["On Passage · H.R. 1", "A bill", nil], row.values_at("q", "t", "a")
    # No title (a Speaker election, or a blank one): the question is the title, shown once.
    s = v.merge("question" => "Election of the Speaker", "measure_label" => nil, "measure_number" => nil, "vote_title" => " ")
    assert_equal [nil, "Election of the Speaker"], Yan.activity_votes([s]).first.values_at("q", "t")
  end

  def test_rollcalls_json_is_built_without_running_liquid_in_titles
    v = EscapingTest::VOTE.merge("measure_title" => "A bill {{ site.title }} {% raw %} <b>")
    pages = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]], files: "*.{html,json}")
    rows = JSON.parse(pages.fetch("/activity/rollcalls.json"))["votes"]
    assert_equal ["A bill {{ site.title }} {% raw %} <b>"], rows.map { |r| r["t"] }
    html = pages["/activity/index.html"]
    assert_includes html, 'data-week="2024-12-30"'
    assert_includes html, 'data-kinds="passage:1"'
  end
end

class HomeModulesTest < Minitest::Test
  include SiteBuild
  include HouseItem

  def vote(id, chamber, date, yea, nay, needed, share: "1/2", posts: true, against: 0)
    { "vote_id" => id, "chamber" => chamber, "vote_date" => date, "yea_count" => yea, "nay_count" => nay,
      "yeas_needed" => needed, "required_share" => share, "bot_posts" => posts,
      "against_party_majority_count" => against }
  end

  def test_closest_votes_sort_by_how_far_the_yeas_fell_from_the_yeas_needed
    rows = Yan.closest_votes([
      vote("h3", "house", "2026-11-12", 215, 209, 213),               # 2 over
      vote("s2", "senate", "2026-11-12", 58, 40, 60, share: "3/5"),   # 2 short
      vote("h2", "house", "2026-11-11", 300, 140, 294, share: "2/3"), # 6 over
      vote("h1", "house", "2026-11-10", 211, 210, 211),               # exactly enough
      vote("s1", "senate", "2026-10-13", 50, 49, 50),                 # outside the 30 days
      vote("q1", "house", "2026-11-12", 0, 0, nil)                    # a quorum call
    ], { "h1" => { "words" => { "yes" => "Aye", "no" => "No" } } }, 2)
    assert_equal "2026-10-14", rows["since"]
    assert_equal "2026-11-12", rows["through"]
    assert_equal "Oct. 14 through Nov. 12, 2026", rows["range"]
    # Two per chamber, nearest first; ties go to the newest.
    assert_equal %w[h1 h3 s2], rows["rows"].map { |r| r["vote"]["vote_id"] }
    # Each vote's own words; Yea and Nay when its page has none.
    assert_equal %w[Aye Yea], rows["rows"].first(2).map { |r| r["words"]["yes"] }
    s2 = rows["rows"].last
    assert_equal "three-fifths of senators", s2["share"]
    assert_equal 59.2, s2["yea_pct"]
    assert_equal 61.2, s2["tick_pct"]
    refute s2.key?("gap")
  end

  def test_a_tie_the_vice_president_broke_sorts_first_and_the_range_keeps_both_years
    rows = Yan.closest_votes([
      vote("s2", "senate", "2026-01-05", 60, 39, 50),
      vote("s1", "senate", "2026-01-02", 50, 50, 51).merge("tie_breaker_by" => "Vice President"),
      vote("s0", "senate", "2025-12-10", 52, 47, 50)
    ])
    assert_equal %w[s1 s0 s2], rows["rows"].map { |r| r["vote"]["vote_id"] }
    assert_equal "Dec. 7, 2025 through Jan. 5, 2026", rows["range"]
  end

  def test_tick_stays_on_the_bar_when_more_yeas_are_needed_than_were_cast
    row = Yan.closest_votes([vote("s1", "senate", "2026-11-12", 40, 10, 60, share: "3/5")])["rows"].first
    assert_equal 100, row["tick_pct"]
  end

  def test_against_lists_posted_votes_with_names_up_to_five
    views = { "h2" => { "against" => [{ "name" => "A" }] }, "h1" => { "against" => Array.new(6) { { "name" => "B" } } } }
    rows = Yan.against_votes([
      vote("h3", "house", "2026-11-12", 1, 0, 1, posts: false, against: 4), # a rule: not posted
      vote("h2", "house", "2026-11-11", 1, 0, 1, against: 1),
      vote("h1", "house", "2026-11-10", 1, 0, 1, against: 6),
      vote("h0", "house", "2026-11-09", 1, 0, 1, against: 0)
    ], views)
    assert_equal %w[h2 h1], rows.map { |r| r["vote"]["vote_id"] }
    assert_equal [{ "name" => "A" }], rows[0]["names"]
    assert_empty rows[1]["names"]
    assert_equal 6, rows[1]["count"]
  end

  def test_modules_are_nil_until_the_export_carries_their_fields
    old = { "vote_id" => "h1", "chamber" => "house", "vote_date" => "2026-11-12" }
    assert_nil Yan.closest_votes([old])
    assert_nil Yan.against_votes([old], {})
    assert_nil Yan.home_week(nil)
    assert_nil Yan.home_week({ "chambers" => [], "last_week" => "2026-11-09" })
  end

  def test_week_shows_the_newest_week_and_bars_on_one_scale
    dates = { "house" => %w[2026-11-10 2026-11-11], "senate" => %w[2026-11-12 2026-10-27 2026-10-28 2026-10-29] }
    vol = Yan.vote_volume(dates.flat_map { |c, ds| ds.map { |d| { "chamber" => c, "vote_date" => d } } })
    week = Yan.home_week(vol, 2)
    assert_equal "2026-11-09", week["start"]
    assert_equal "2026-11-02", week["first"]
    house, senate = week["chambers"]
    assert_equal [2, 1], [house["total"], senate["total"]]
    assert_equal [0.0, 100.0], house["bars"].map { |b| b["pct"] }
    assert_equal [0.0, 50.0], senate["bars"].map { |b| b["pct"] }
    assert_equal "Senate roll calls per week, week of Nov. 2, 2026 to week of Nov. 9, 2026: 0, 1", senate["label"]
  end

  def test_home_page_renders_the_closest_votes_lines_and_hides_rows_past_the_limit
    member = EscapingTest::MEMBER.merge("official_full_name" => "Jane Doe")
    doc = { "positions" => { "Z000001" => "Aye" }, "party_totals" => { "R" => { "yes" => 1 } },
            "caucus_majority_position" => { "R" => "yes" }, "against_party_majority" => [], "summary" => nil }
    base = { "congress" => 119, "session" => 2, "question" => "On Passage", "result" => "Passed",
             "measure_title" => "A bill", "bot_posts" => false, "against_party_majority_count" => 0 }
    votes = (1..4).map do |roll|
      v = vote("h119-2-#{format("%04d", roll)}", "house", "2026-11-1#{roll}", 1, roll - 1, 1)
      [base.merge(v).merge("roll_number" => roll), doc]
    end
    tie = vote("s119-2-0001", "senate", "2026-11-10", 50, 50, 51)
          .merge(base).merge("roll_number" => 1, "tie_breaker_by" => "Vice President of the United States")
    html = build_site([member], votes + [[tie, doc]]).fetch("/index.html")
    closest = html[%r{<section aria-labelledby="close-h".*?</section>}m]
    assert_includes closest, "Roll calls from Oct. 16 through Nov. 14, 2026"
    assert_includes closest, "1 Aye, 0 No · 1 needed, a majority of those voting"
    assert_includes closest, "50 Aye, 50 No · Tie broken by the Vice President of the United States"
    refute_includes closest, "51 needed"
    # No tick on a tie-break: the needed count leaves out the tie-breaking vote.
    assert_equal 3, closest.scan('class="tick"').size
    # Three per chamber, three shown before the tabs run: the fourth row starts hidden.
    assert_equal 4, closest.scan('<li class="close-item"').size
    assert_equal 1, closest.scan(/<li class="close-item"[^>]* hidden>/).size
  end

  # A chamber tab hides a module with no rows for that chamber, so each module
  # lists the chambers it has rows for; without JS, Coming up shows three per
  # chamber, as the tabs do.
  def test_modules_list_their_chambers_and_coming_up_starts_rows_past_three_hidden
    member = EscapingTest::MEMBER.merge("official_full_name" => "Jane Doe")
    doc = { "positions" => { "Z000001" => "Nay" }, "party_totals" => { "R" => { "no" => 1 } },
            "caucus_majority_position" => { "R" => "yes" },
            "against_party_majority" => [{ "bioguide_id" => "Z000001", "position" => "Nay" }], "summary" => nil }
    v = vote("h119-2-0001", "house", "2026-11-12", 0, 1, 1, against: 1)
        .merge("congress" => 119, "session" => 2, "roll_number" => 1, "question" => "On Passage", "result" => "Failed")
    # A Senate vote with no member against their party: in Closest votes only.
    s = vote("s119-2-0001", "senate", "2026-11-11", 50, 49, 50)
        .merge("congress" => 119, "session" => 2, "roll_number" => 1, "question" => "On Passage", "result" => "Passed")
    senate = (1..4).map do |i|
      { "chamber" => "senate", "item_id" => "s#{i}", "filed_date" => "2026-11-12", "question" => "On the Cloture Motion",
        "measure_label" => "PN#{i}", "title" => "Nomination #{i}", "vote_id" => nil }
    end
    house_item = house("h1", "H.R. 1", "A House bill")
    built = ->(items) do
      build_site([member], [[v, doc], [s, doc.merge("against_party_majority" => [])]], time: "2026-11-13 12:00:00 -0500",
                 schedule: { "items" => items, "senate_next_convene_et" => "2026-11-16T15:00:00" }).fetch("/index.html")
    end
    chambers = ->(page, id) { page[/<section aria-labelledby="#{id}" data-row data-chamber="([^"]*)">/, 1] }
    html = built.call(senate + [house_item])
    # The tabs split the value on spaces: exactly one between chambers.
    assert_equal "senate house", chambers.call(html, "soon-h")
    assert_equal "senate", chambers.call(built.call(senate), "soon-h")
    assert_equal "house", chambers.call(built.call([house_item]), "soon-h")
    assert_equal %w[house senate], chambers.call(html, "close-h").split(" ").sort
    assert_equal "house", chambers.call(html, "against-h")
    soon = html[%r{<section aria-labelledby="soon-h".*?</section>}m]
    assert_equal 5, soon.scan('<li class="vote-item"').size
    assert_equal ["Nomination 4"], soon.scan(%r{<li class="vote-item"[^>]* hidden>.*?<span class="t">(.*?)</span>}m).flatten
    # The lead takes two-thirds only beside the week's column.
    assert_includes html, '<div class="front has-side">'
    assert_includes html, '<aside class="side"'
  end

  # A build with votes always has a week, so the plugin's is replaced with none.
  def test_lead_has_no_side_column_without_a_week
    real = Yan.method(:home_week)
    Yan.define_singleton_method(:home_week) { |*| nil }
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/index.html")
    assert_includes html, '<div class="front">'
    assert_includes html, '<article class="lead">'
    refute_includes html, "has-side"
    refute_includes html, '<aside class="side"'
  ensure
    Yan.define_singleton_method(:home_week, real)
  end

  # The member's seat code comes from member data: escaped in the
  # against-majority list.
  def test_against_names_escape_the_seat_code
    member = EscapingTest::MEMBER.merge("official_full_name" => "Jane Doe", "state" => %q("<x>&'))
    html = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/index.html")
    against = html[%r{<section aria-labelledby="against-h".*?</section>}m]
    assert_includes against, "(R-&quot;&lt;x&gt;&amp;&#39;-4)"
    refute_includes against, "<x>"
  end

  # A vote with more than three members against their party shows three, then
  # "and N more" linking to the vote page; with three or fewer there is no link.
  def test_against_caps_names_at_three_with_a_more_link
    against_for = lambda do |n|
      ids = (1..n).map { |i| format("Z%06d", i) }
      members = ids.each_with_index.map do |id, i|
        EscapingTest::MEMBER.merge("bioguide_id" => id, "official_full_name" => "Member #{i}", "last_name" => "Last#{i}")
      end
      doc = EscapingTest::DOC.merge("positions" => ids.to_h { |id| [id, "Nay"] },
                                    "against_party_majority" => ids.map { |id| { "bioguide_id" => id, "position" => "Nay" } })
      vote = EscapingTest::VOTE.merge("against_party_majority_count" => n)
      build_site(members, [[vote, doc]]).fetch("/index.html")[%r{<section aria-labelledby="against-h".*?</section>}m]
    end

    five = against_for.call(5)
    vote_url = five[/<a class="headline-link" href="([^"]*)"/, 1]
    assert_equal 3, five.scan('<a class="against-member"').size
    assert_equal 1, five.scan(%r{<a class="against-more soft" href="#{Regexp.escape(vote_url)}">and 2 more members</a>}).size

    four = against_for.call(4)
    assert_equal 3, four.scan('<a class="against-member"').size
    assert_includes four, ">and 1 more member</a>"

    refute_includes against_for.call(3), "against-more"
  end

  # Each member named in the module has a small portrait beside the name, with their
  # initials underneath for when there is no portrait yet.
  def test_against_members_show_a_portrait_with_initials
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/index.html")
    against = html[%r{<section aria-labelledby="against-h".*?</section>}m]
    assert_includes against, '<span class="portrait sm">'
    assert_includes against, '<span class="initials" aria-hidden="true" data-pagefind-ignore>JD</span>'
    assert_includes against, "images/congress/225x275/Z000001.jpg"
  end
end

# The home page's new-members section: members new to their chamber this
# Congress, for its first NEW_MEMBERS_DAYS days.
class NewMembersTest < Minitest::Test
  include SiteBuild

  def member(id, chamber, state, first_start, last_name: "Doe", district: nil, **extra)
    { "bioguide_id" => id, "first_name" => "Pat", "last_name" => last_name, "official_full_name" => "Pat #{last_name}",
      "party" => "D", "caucus_party" => "D", "chamber" => chamber, "state" => state, "district" => district,
      "is_current" => true, "is_voting_member" => true, "last_congress" => 120,
      "chamber_first_term_start" => first_start, "chamber_terms" => 1 }.merge(extra.transform_keys(&:to_s))
  end

  MEMBERS = [
    # Returning members: not new.
    { "bioguide_id" => "R000001", "chamber" => "house", "state" => "OH", "district" => 3, "is_current" => true,
      "last_congress" => 120, "chamber_first_term_start" => "2025-01-03" },
    { "bioguide_id" => "R000002", "chamber" => "senate", "state" => "AL", "is_current" => true,
      "last_congress" => 120, "chamber_first_term_start" => "2011-01-05" },
    # A former member, and one with no term data: not new.
    { "bioguide_id" => "R000003", "chamber" => "house", "state" => "OH", "district" => 4, "is_current" => false,
      "last_congress" => 120, "chamber_first_term_start" => "2027-01-03" },
    { "bioguide_id" => "R000004", "chamber" => "house", "state" => "OH", "district" => 5, "is_current" => true,
      "last_congress" => 120 }
  ].freeze

  def fresh
    [member("N000001", "house", "TX", "2027-01-03", district: 12),
     member("N000002", "house", "TX", "2027-01-03", district: 2),
     # Alaska sorts before Alabama by code, after it by name.
     member("N000003", "house", "AK", "2027-01-03", district: 0),
     member("N000004", "house", "AL", "2027-01-03", district: 1),
     # From the House to the Senate: a new senator.
     member("N000005", "senate", "MI", "2027-01-03", last_name: "Roe",
            other_chamber_from_year: 2019, other_chamber_to_year: 2027),
     member("N000006", "senate", "MI", "2027-01-03", last_name: "Bee")]
  end

  def test_congress_start_is_jan_3_of_its_first_year
    assert_equal Date.new(2025, 1, 3), Yan.congress_start(119)
    assert_equal Date.new(2027, 1, 3), Yan.congress_start("120")
  end

  def test_lists_members_new_to_their_chamber_senate_first_each_by_state_name_district_and_name
    got = Yan.new_members(MEMBERS + fresh, 120, Date.new(2027, 1, 10))
    assert_equal 120, got["congress"]
    assert_equal "2027-01-03", got["start"]
    assert_equal "2027-04-12", got["until"]
    assert_equal %w[senate house], got["chambers"].map { |c| c["chamber"] }
    assert_equal %w[Senate House], got["chambers"].map { |c| c["name"] }
    senate, house = got["chambers"].map { |c| c["members"].map { |m| m["bioguide_id"] } }
    assert_equal %w[N000006 N000005], senate
    assert_equal %w[N000004 N000003 N000002 N000001], house
    assert_equal got["chambers"][1]["members"], got["chambers"][1]["shown"]
    assert_empty got["chambers"][1]["more"]
  end

  def test_a_malformed_start_date_leaves_the_member_out_and_one_chamber_stands_alone
    odd = [member("B000001", "house", "OH", ""), member("B000002", "house", "OH", "soon"),
           member("B000003", "house", "OH", "2027-01-03", district: 7)]
    got = Yan.new_members(odd, 120, Date.new(2027, 1, 10))
    assert_equal %w[house], got["chambers"].map { |c| c["chamber"] }
    assert_equal %w[B000003], got["chambers"].first["members"].map { |m| m["bioguide_id"] }
  end

  def test_members_past_the_first_eight_go_under_more
    many = (1..10).map { |i| member(format("M%06d", i), "house", "OH", "2027-01-03", district: i) }
    house = Yan.new_members(many, 120, Date.new(2027, 1, 10))["chambers"].first
    assert_equal (1..8).map { |i| format("M%06d", i) }, house["shown"].map { |m| m["bioguide_id"] }
    assert_equal %w[M000009 M000010], house["more"].map { |m| m["bioguide_id"] }
  end

  def test_shown_from_the_first_day_for_100_days_and_nil_with_no_new_members
    all = MEMBERS + fresh
    assert_nil Yan.new_members(all, 120, Date.new(2027, 1, 2))
    refute_nil Yan.new_members(all, 120, Date.new(2027, 1, 3))
    refute_nil Yan.new_members(all, 120, Date.new(2027, 4, 12))
    assert_nil Yan.new_members(all, 120, Date.new(2027, 4, 13))
    assert_nil Yan.new_members(MEMBERS, 120, Date.new(2027, 1, 10))
    # Still the 119th: its members' first terms are long past its 100 days.
    assert_nil Yan.new_members(all, 119, Date.new(2026, 12, 23))
  end

  def test_home_page_shows_the_section_in_the_window_only
    # Five more House members, so the House has nine: one under Show all.
    ohio = (1..5).map { |i| member(format("M%06d", i), "house", "OH", "2027-01-03", district: i) }
    built = ->(time) { build_site(fresh + ohio, [[EscapingTest::VOTE, EscapingTest::DOC]], congress: 120, time: time).fetch("/index.html") }
    html = built.call("2027-01-10 12:00:00 -0500")
    section = html[%r{<section class="new-members group".*?</section>}m]
    assert section, "the section is shown"
    assert_includes section, 'data-row data-chamber="senate house"'
    assert_includes section, "New in the 120th Congress"
    assert_includes section, "The 120th Congress began Jan. 3, 2027."
    assert_includes section, "Senate · 2 new"
    assert_includes section, "House · 9 new"
    assert_includes section, 'href="/members/N000005/"'
    assert_includes section, "In the House, 2019–2027"
    assert_includes section, "D · Alaska, At Large"
    assert_equal 11, section.scan('class="portrait sm"').size
    # Only the House has more than eight: its ninth (Texas's 12th, last by state) is under Show all.
    assert_equal 1, section.scan("<details").size
    more = section[%r{<details class="new-members-more">.*?</details>}m]
    assert_includes more, "Show all 9 new House members"
    assert_equal ['href="/members/N000001/"'], more.scan(%r{href="/members/[^"]*"})
    # A group of its own, after the latest votes group and before "A closer look".
    assert html.index('<div class="modules two">') < html.index(section)
    assert html.index(section) < html.index('aria-labelledby="closer-h"')

    refute_includes built.call("2027-04-13 12:00:00 -0400"), 'class="new-members"'
  end
end

# House ads (the maker's other projects) go on explainer pages only, never on
# vote, member, bill or other data pages; /about has a credit card instead.
class HouseAdTest < Minitest::Test
  include SiteBuild

  EXPLAINERS = ["/how/bills/index.html", "/how/dictionary/index.html", "/how/expulsion/index.html",
                "/how/house-and-senate/index.html", "/how/missed-votes/index.html",
                "/how/opening-prayers/index.html", "/how/voting/index.html",
                "/how/when-congress-meets/index.html", "/how/amendments-between-chambers/index.html",
                "/how/caucuses/index.html", "/how/independents/index.html", "/how/leaders/index.html", "/how/vetoes/index.html", "/how/censure/index.html",
                "/how/campaign-finance/index.html", "/how/lobbying/index.html", "/how/motions/index.html", "/how/new-congress/index.html",
                "/how/war-powers/index.html"].freeze

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def links(html)
    html.scan(/<a [^>]*>/)
  end

  def test_explainer_pages_end_main_with_one_slot_of_both_units_the_first_shown
    EXPLAINERS.each do |path|
      html = pages.fetch(path)
      assert_equal 1, html.scan('<aside class="house-ad-slot"').size, path
      assert_includes html, '<link rel="stylesheet" href="/assets/css/house-ads.css">', path
      slot = html[%r{<aside class="house-ad-slot".*?</aside>}m]
      assert html.index(slot) < html.index("</main>"), "#{path}: the slot sits inside <main>"
      assert_match(%r{</aside>\s*</main>}, html, "#{path}: the slot ends <main>")
      assert_includes slot, "data-pagefind-ignore"
      assert_includes slot, "From the maker of Yeas &amp; Nays"
      assert_equal ['<div data-house-ad="keepscore">', '<div data-house-ad="hiringradar" hidden>'],
                   slot.scan(/<div data-house-ad="[^"]*"[^>]*>/)
      assert_includes slot, "Math.random()"
      refute_includes slot, "<script src", "no third-party or external script"
      slot.scan(/<img [^>]*>/).each { |img| assert_includes img, 'loading="lazy"', img }
    end
  end

  def test_each_unit_is_one_tracked_link
    slot = pages.fetch("/how/bills/index.html")[%r{<aside class="house-ad-slot".*?</aside>}m]
    units = slot.split(/<div data-house-ad=/).drop(1)
    assert_equal 2, units.size
    { "keepscore" => "https://keepscorebaseball.com/scorebooks?", "hiringradar" => "https://hiringradarjobs.com/?" }
      .zip(units).each do |(unit, href), html|
        a = links(html)
        assert_equal 1, a.size, unit
        assert_includes a.first, %(href="#{href}utm_source=yeasandnays&amp;utm_medium=house-ad&amp;utm_content=how-bills")
        assert_includes a.first, 'data-umami-event="house-ad-click"'
        assert_includes a.first, %(data-umami-event-unit="#{unit}")
        assert_includes a.first, 'target="_blank" rel="noopener"'
        if unit == "keepscore"
          # Named by its visible text: an aria-label that differs from it fails WCAG 2.5.3.
          refute_includes a.first, "aria-label", unit
          assert_includes html, 'alt="KeepScore"'
        else
          assert_match(/aria-label="[^"]+"/, a.first)
        end
      end
  end

  def test_no_other_page_has_a_house_ad
    assert_includes pages.keys, "/votes/119/house/1/1/index.html"
    assert pages.keys.any? { |p| p.start_with?("/members/") && p != "/members/index.html" }, "a member page"
    (pages.keys - EXPLAINERS).each do |path|
      refute_includes pages[path], "house-ad-slot", path
      refute_includes pages[path], "house-ads.css", path
    end
  end

  # Only the default layout includes the slot, and only explainer pages opt in.
  def test_only_explainer_sources_opt_in
    sources = Dir[File.join(SOURCE, "{_layouts,_includes,**}", "*.html")].reject { |f| f.match?(%r{/(_site|vendor|node_modules)/}) }
    including = sources.select { |f| File.read(f).include?("house-ad.html") }.map { |f| f.delete_prefix(SOURCE) }
    assert_equal ["/_layouts/default.html"], including.uniq
    opted_in = sources.select { |f| File.read(f) =~ /\A---\n(?:.*\n)*?house_ad: true\n/ }.map { |f| f.delete_prefix(SOURCE) }
    assert_equal EXPLAINERS.sort, opted_in.uniq.sort
  end

  def test_about_has_three_credit_rows_and_no_rotating_ad
    about = pages.fetch("/about/index.html")
    refute_includes about, "house-ad-slot"
    refute_includes about, "data-house-ad"
    card = about[%r{<div class="credit">.*?</ul>\s*</div>}m]
    rows = links(card)
    assert_equal 3, rows.size
    %w[rachelsprague.com keepscorebaseball.com hiringradarjobs.com].zip(rows).each do |host, a|
      assert_includes a, %(href="https://#{host}/?utm_source=yeasandnays&amp;utm_medium=house-ad&amp;utm_content=about")
      assert_includes a, 'data-umami-event="house-ad-click"'
    end
    assert_equal ["rachelsprague.com", "KeepScore", "HiringRadar"], card.scan(%r{<span class="credit-name">([^<]*)</span>}).flatten
  end
end
