# Tests for _plugins/yan_data.rb: members. Run all with `make sitetest`.

require_relative "yan_data_helper"

# A member's sponsored list is null until first fetched (no section; a fetch
# can fail), then [] (an empty section) or the bills introduced in their last Congress.
class MemberSponsoredTest < Minitest::Test
  include SiteBuild

  # The member page's sponsored section, or nil when there is none.
  def section(sponsored)
    files = { "Z000001" => { "sponsored" => sponsored, "cosponsored" => [] } }
    @page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
            .fetch("/members/Z000001/index.html")
    @page[%r{<section aria-labelledby="bills-h".*?</section>}m]
  end

  def test_no_section_until_the_list_is_fetched
    assert_nil section(nil)
    assert_includes @page, '<section aria-labelledby="cosponsored-h"'
  end

  def test_an_empty_list_says_none
    s = section([])
    assert_includes s, "0 in the 119th Congress"
    assert_includes s, "No bills or resolutions introduced in the 119th Congress."
  end
end

# A member's cosponsored list is null until first fetched (no section), then
# [] (an empty section) or the bills cosponsored in their last Congress.
class MemberCosponsoredTest < Minitest::Test
  include SiteBuild

  # The member page's cosponsored section, or nil when there is none.
  def section(cosponsored)
    files = { "Z000001" => { "sponsored" => [], "cosponsored" => cosponsored } }
    @page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
            .fetch("/members/Z000001/index.html")
    @page[%r{<section aria-labelledby="cosponsored-h".*?</section>}m]
  end

  # The bill titles in a section, in order.
  def titles(html)
    html.scan(%r{<a class="t headline-link"[^>]*>([^<]*)</a>}).flatten
  end

  def test_no_section_until_the_list_is_fetched
    assert_nil section(nil)
    # The page itself rendered, with the sections around the missing one.
    assert_includes @page, '<section aria-labelledby="bills-h"'
    assert_includes @page, '<section aria-labelledby="activity-h"'
  end

  def test_an_empty_list_says_none
    s = section([])
    assert_includes s, "Bills cosponsored"
    assert_includes s, "0 in the 119th Congress"
    assert_includes s, "No bills or resolutions cosponsored in the 119th Congress."
  end

  def test_bills_are_listed_with_their_latest_action_and_vote
    s = section([BILL])
    assert_includes s, "1 in the 119th Congress"
    assert_includes s, "S. 7 · Introduced Feb. 1, 2025"
    assert_includes s, %(<a class="t headline-link" href="#{BILL["congress_gov_url"]}">A bill to rename a post office</a>)
    assert_includes s, "Latest action, March 4, 2025: Read twice and referred to committee."
    assert_includes s, '<span class="how"><a class="link" href="/votes/119/house/1/1/">Recorded vote →</a></span>'
    assert_includes s, '<li class="vrow"'
    refute_includes s, "no-vote"
    refute_includes s, "No bills or resolutions cosponsored"
    refute_includes s, "Show all"
  end

  # A bill's sponsor, when known and a member on the site, shows with a portrait; an
  # unknown or unlisted sponsor leaves the row without the line.
  def test_a_bills_sponsor_shows_with_a_portrait
    sponsor = EscapingTest::MEMBER.merge("bioguide_id" => "Z000002", "official_full_name" => "Sam Roe",
                                         "first_name" => "Sam", "last_name" => "Roe")
    bills = [BILL.merge("sponsor_bioguide_id" => "Z000002"),
             BILL.merge("title" => "Unknown sponsor", "sponsor_bioguide_id" => nil),
             BILL.merge("title" => "Unlisted sponsor", "sponsor_bioguide_id" => "Z999999")]
    files = { "Z000001" => { "sponsored" => [], "cosponsored" => bills } }
    page = build_site([EscapingTest::MEMBER, sponsor], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
           .fetch("/members/Z000001/index.html")
    s = page[%r{<section aria-labelledby="cosponsored-h".*?</section>}m]
    assert_equal 1, s.scan("Introduced by").size
    assert_includes s, %(Introduced by <a class="link" href="/members/Z000002/">Sam Roe</a>)
    assert_includes s, "congress/225x275/Z000002.jpg"
    assert_includes s, '<span class="portrait xs" data-initials="SR">'
  end

  # In one list, only the row without a recorded vote leaves out the vote-link cell.
  def test_only_rows_without_a_vote_drop_the_vote_link_cell
    s = section([BILL, BILL.merge("title" => "No vote yet", "latest_vote_id" => nil)])
    with_vote, without = s.scan(%r{<li class="vrow.*?</li>}m)
    assert_includes with_vote, '<li class="vrow" data-row'
    assert_includes with_vote, '<span class="how"><a class="link" href="/votes/119/house/1/1/">Recorded vote →</a></span>'
    assert_includes without, '<li class="vrow no-vote" data-row'
    assert_includes without, "No vote yet"
    refute_includes without, 'class="how"'
  end

  # The first five show; the rest go under "Show all".
  def test_more_than_five_bills_fold_the_rest_under_show_all
    bills = (1..6).map { |n| BILL.merge("measure_label" => "S. #{n}", "title" => "Bill #{n}") }
    s = section(bills)
    assert_includes s, "6 in the 119th Congress"
    parts = s.split("<summary")
    assert_equal 2, parts.size
    shown, folded = parts
    assert_equal (1..5).map { |n| "Bill #{n}" }, titles(shown)
    assert_includes folded, "Show all 6</summary>"
    assert_equal ["Bill 6"], titles(folded)
  end

  def test_exactly_five_bills_all_show_with_no_show_all
    s = section((1..5).map { |n| BILL.merge("measure_label" => "S. #{n}", "title" => "Bill #{n}") })
    assert_includes s, "5 in the 119th Congress"
    assert_equal (1..5).map { |n| "Bill #{n}" }, titles(s)
    refute_includes s, "<summary"
    refute_includes s, "Show all"
  end

  def test_a_bill_with_no_dates_action_or_vote_shows_only_its_label_and_title
    bare = BILL.merge("introduced_date" => nil, "latest_action_date" => nil, "latest_action_text" => nil,
                      "latest_vote_id" => nil)
    s = section([bare])
    assert_includes s, %(<span class="kicker muted nums">S. 7</span>)
    assert_equal ["A bill to rename a post office"], titles(s)
    refute_includes s, "Introduced"
    refute_includes s, "Latest action"
    refute_includes s, "Recorded vote"
  end

  def test_titles_and_labels_are_escaped
    s = section([BILL.merge("measure_label" => "S. <7>", "title" => %q(A "bill" <b>to</b> & 'rename'))])
    assert_includes s, "S. &lt;7&gt;"
    assert_equal ["A &quot;bill&quot; &lt;b&gt;to&lt;/b&gt; &amp; &#39;rename&#39;"], titles(s)
    refute_includes s, "<b>to</b>"
  end
end

# Member bill lists come one group per fetched Congress; a page shows the
# member's last Congress.
class CongressBillsTest < Minitest::Test
  LISTS = [{ "congress" => 120, "bills" => [{ "bill_id" => "120-hr-2" }] },
           { "congress" => 119, "bills" => [{ "bill_id" => "119-hr-1" }] }].freeze

  def test_picks_the_congress_group
    assert_equal [{ "bill_id" => "119-hr-1" }], Yan.congress_bills(LISTS, 119)
    assert_equal [{ "bill_id" => "120-hr-2" }], Yan.congress_bills(LISTS, 120)
  end

  def test_a_congress_not_fetched_or_no_lists_is_nil
    assert_nil Yan.congress_bills(LISTS, 118)
    assert_nil Yan.congress_bills(nil, 119)
  end

  # Exported before lists were grouped: one Congress's bills as a plain list.
  def test_an_ungrouped_list_is_returned_as_is
    assert_equal [{ "bill_id" => "119-hr-1" }], Yan.congress_bills([{ "bill_id" => "119-hr-1" }], 119)
    assert_equal [], Yan.congress_bills([], 119)
  end

  def test_earlier_groups_are_every_other_congress_newest_first
    lists = [LISTS[1], { "congress" => 118, "bills" => [] }, LISTS[0]]
    assert_equal [119, 118], Yan.earlier_congress_bills(lists, 120).map { |g| g["congress"] }
    assert_equal [120, 118], Yan.earlier_congress_bills(lists, 119).map { |g| g["congress"] }
    assert_equal [], Yan.earlier_congress_bills(nil, 120)
    assert_equal [], Yan.earlier_congress_bills([{ "bill_id" => "119-hr-1" }], 120)
  end
end

# A member page across Congresses: stats, term line and bill lists name the
# member's last Congress (not the site's), with earlier Congresses below.
class MemberCongressesTest < Minitest::Test
  include SiteBuild

  CONGRESS_119 = STATS_119.merge("congress" => 119, "served_from" => "2025-01-03", "served_to" => "2027-01-03").freeze
  BILL = MemberCosponsoredTest::BILL

  def page(member, files = { "sponsored" => [], "cosponsored" => [] })
    @site = build_site([EscapingTest::MEMBER.merge(member)], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       member_files: { "Z000001" => files })
    @site.fetch("/members/Z000001/index.html")
  end

  def section(html, id)
    html[%r{<section aria-labelledby="#{id}".*?</section>}m]
  end

  # A returning member from Jan. 3 until their chamber's first 120th roll call.
  def test_a_last_congress_with_no_roll_calls_yet_shows_earlier_congresses
    html = page("last_congress" => 120, "served_from" => "2027-01-03", "served_to" => "2029-01-03",
                "congresses" => [{ "congress" => 120, "served_from" => "2027-01-03", "roll_calls" => nil },
                                 CONGRESS_119])
    s = section(html, "stats-h")
    assert_includes s, ">120th Congress</h2>"
    assert_includes s, "No roll calls yet in the 120th Congress."
    refute_includes s, '<div class="tiles'
    assert_includes s, "<th scope=\"row\">119th</th><td class=\"r\" style=\"white-space: nowrap\">665 of 685</td><td class=\"r\">2.9%</td><td class=\"r\">98.0%</td>"
    assert_includes html, "In office in the 120th Congress since Jan. 3, 2027"
    refute_includes html, "this Congress"
  end

  # A returning member on a 120th roll call before congress-legislators lists their new term.
  def test_a_last_congress_with_roll_calls_but_no_term_dates
    html = page(STATS_119.merge("last_congress" => 120, "served_in_congress" => false,
                                "served_from" => nil, "served_to" => nil,
                                "congresses" => [STATS_119.merge("congress" => 120), CONGRESS_119]))
    s = section(html, "stats-h")
    assert_includes s, ">120th Congress</h2>"
    assert_includes s, '<div class="tiles'
    assert_includes s, "<th scope=\"row\">119th</th>"
    refute_includes s, "<th scope=\"row\">120th</th>"
    refute_includes html, "In office in the"
    refute_includes html, "Former member"
  end

  def test_a_member_with_one_congress_has_tiles_and_no_table
    s = section(page(STATS_119.merge("congresses" => [CONGRESS_119])), "stats-h")
    assert_includes s, ">119th Congress</h2>"
    assert_includes s, '<div class="tiles'
    refute_includes s, "Earlier Congresses"
  end

  def test_a_former_member_reads_as_former_with_their_last_congress
    html = page(STATS_119.merge("is_current" => false, "served_from" => "2025-01-03", "served_to" => "2025-05-21",
                                "congresses" => [CONGRESS_119]))
    assert_includes html, "Former member · Served in the 119th Congress Jan. 3, 2025–May 21, 2025"
    assert_includes section(html, "stats-h"), ">119th Congress</h2>"
    refute_includes html, "In office"
  end

  # The 120th's lists aren't fetched yet; the 119th's go in collapsed sections.
  def test_last_congress_120_with_only_a_119th_list
    files = { "sponsored" => [{ "congress" => 119, "bills" => [BILL] }],
              "cosponsored" => [{ "congress" => 119, "bills" => [] }] }
    html = page(STATS_119.merge("last_congress" => 120, "congresses" => [CONGRESS_119]), files)
    s = section(html, "bills-h")
    assert_includes s, %(<summary class="small nums">119th Congress (1)</summary>)
    assert_includes s, ">A bill to rename a post office</a>"
    assert_includes s, 'href="/votes/119/house/1/1/">Recorded vote →</a>'
    refute_includes s, "in the 120th Congress"
    c = section(html, "cosponsored-h")
    assert_includes c, "119th Congress (0)</summary>"
    assert_includes c, "No bills or resolutions cosponsored in the 119th Congress."
    refute_includes html, "this Congress"
  end

  def test_earlier_lists_follow_the_last_congress_list
    files = { "sponsored" => [{ "congress" => 120, "bills" => [BILL.merge("title" => "New bill")] },
                              { "congress" => 119, "bills" => [BILL] }],
              "cosponsored" => [] }
    s = section(page({ "last_congress" => 120 }, files), "bills-h")
    assert_includes s, "1 in the 120th Congress"
    assert_operator s.index("New bill"), :<, s.index("119th Congress (1)")
  end

  # Exports from before per-Congress stats: no last_congress or congresses.
  def test_an_older_export_reads_as_meta_congress
    s = section(page(STATS_119.merge("last_congress" => nil)), "stats-h")
    assert_includes s, ">119th Congress</h2>"
    refute_includes s, "Earlier Congresses"
  end

  def test_directory_lists_former_members_hidden_until_chosen
    former = EscapingTest::MEMBER.merge("bioguide_id" => "F000001", "official_full_name" => "Fay Former",
                                        "is_current" => false, "served_to" => "2025-05-21")
    delegate = former.merge("bioguide_id" => "D000001", "official_full_name" => "Dee Delegate", "state" => "GU",
                            "is_voting_member" => false)
    positions = { "Z000001" => "Nay", "F000001" => "Yea", "D000001" => "Yea" }
    vote = [EscapingTest::VOTE, EscapingTest::DOC.merge("positions" => positions)]
    html = build_site([EscapingTest::MEMBER, former, delegate], [vote]).fetch("/members/index.html")
    refute_includes html, "Dee Delegate"
    rows = html.scan(%r{<li data-row data-status="(\w+)".*?</li>}m).flatten
    assert_equal %w[current former], rows
    assert_match %r{<li data-row data-status="former"[^>]* hidden>.*?Fay Former.*?Served until May 21, 2025}m, html
    assert_includes html, %(<option value="current" selected>Current members</option><option value="former">Former members</option>)
    assert_includes html, 'data-count-of="status"'
  end
end

# Resolutions about a member, from _data/member_resolutions.yml (Yan.member_resolutions).
class MemberResolutionsTest < Minitest::Test
  include SiteBuild

  ENTRY = { "congress" => 119, "bill_type" => "hres", "bill_number" => 10, "kind" => "censure",
            "bioguide_id" => "A000001" }.freeze

  def vote(id, number, roll, date, question, result, title: "Censuring Representative A")
    { "vote_id" => id, "congress" => 119, "chamber" => "house", "session" => 1, "roll_number" => roll,
      "vote_date" => date, "bill_type" => "hres", "bill_number" => number.to_s, "measure_label" => "H.Res. #{number}",
      "measure_title" => title, "question" => question, "result" => result,
      "url" => "/votes/119/house/1/#{roll}/", "bill_url" => "/bills/119/hres-#{number}/" }
  end

  # Every roll call on a listed resolution, oldest first; resolutions newest
  # first; a resolution no entry names, or one with no roll call, is left out.
  def test_groups_roll_calls_by_resolution_for_each_member
    table = vote("h1", 10, 5, "2025-03-05", "On Motion to Table", "Failed")
    adopt = vote("h2", 10, 6, "2025-03-06", "On Agreeing to the Resolution", "Passed", title: " ")
    later = vote("h3", 20, 9, "2025-09-03", "On Motion to Refer", "Passed", title: "Censuring Representative A again")
    other = vote("h4", 30, 12, "2025-10-01", "On Agreeing to the Resolution", "Passed")
    entries = [ENTRY, ENTRY.merge("bill_number" => 20), ENTRY.merge("bill_number" => 40, "bioguide_id" => "B000002")]
    out = Yan.member_resolutions(entries, [other, adopt, later, table], {})
    assert_equal ["A000001"], out.keys
    rs = out["A000001"]
    assert_equal ["/bills/119/hres-20/", "/bills/119/hres-10/"], rs.map { |r| r["url"] }
    assert_equal ["H.Res. 20", "Censuring Representative A again"], rs[0].values_at("label", "title")
    # The title from the newest roll call that has one.
    assert_equal "Censuring Representative A", rs[1]["title"]
    assert_equal [%w[h1 On\ Motion\ to\ Table Failed], %w[h2 On\ Agreeing\ to\ the\ Resolution Passed]],
                 rs[1]["rows"].map { |r| r.values_at("vote_id", "question", "result") }
    assert_equal({ "url" => "/how/censure/", "label" => "How censure works" }, rs[1]["more"])
    refute rs[1].key?("order")
    assert_equal({}, Yan.member_resolutions(nil, [table], {}))
  end

  def test_each_kind_links_its_explainer
    v = vote("h1", 10, 5, "2025-03-05", "On Agreeing to the Resolution", "Passed")
    more = ->(kind) { Yan.member_resolutions([ENTRY.merge("kind" => kind)], [v], {})["A000001"][0]["more"]["url"] }
    assert_equal ["/how/censure/", "/how/censure/", "/how/expulsion/"], %w[censure reprimand expulsion].map(&more)
  end

  # A typo stops the build, naming the entry and the field, rather than
  # dropping a resolution from a member's page.
  def test_a_malformed_or_repeated_entry_stops_the_build
    bad = {
      "congress" => "119", "bill_type" => "hr", "bill_number" => "10", "kind" => "condemn", "bioguide_id" => "a000001"
    }
    bad.each do |field, value|
      e = assert_raises(ArgumentError) { Yan.member_resolutions([ENTRY, ENTRY.merge(field => value)], [], {}) }
      assert_equal "member_resolutions.yml entry 2: bad #{field}", e.message
    end
    assert_raises(ArgumentError) { Yan.member_resolutions(["G000553"], [], {}) }
    e = assert_raises(ArgumentError) { Yan.member_resolutions([ENTRY, ENTRY.dup], [], {}) }
    assert_equal "member_resolutions.yml entry 2: listed twice", e.message
    # The same resolution about two members is fine.
    Yan.member_resolutions([ENTRY, ENTRY.merge("bioguide_id" => "B000002")], [], {})
  end

  # The committed file lists H.Res. 189 (119th) about G000553; the export
  # here has its two roll calls, under a title with HTML's special characters.
  def test_member_page_lists_the_resolution_and_its_roll_calls
    member = EscapingTest::MEMBER.merge("bioguide_id" => "G000553")
    base = EscapingTest::VOTE.merge("bill_type" => "hres", "bill_number" => "189", "measure_label" => "H.Res. 189",
                                    "measure_title" => %q(Censuring "A" <b> & O'B), "sponsor_bioguide_id" => nil)
    table = base.merge("vote_id" => "h119-1-0060", "roll_number" => 60, "vote_date" => "2025-03-05",
                       "question" => "On Motion to Table", "result" => "Failed")
    adopt = base.merge("vote_id" => "h119-1-0062", "roll_number" => 62, "vote_date" => "2025-03-06",
                       "question" => "On Agreeing to the Resolution", "result" => "Passed")
    doc = EscapingTest::DOC.merge("positions" => { "G000553" => "Nay" },
                                  "against_party_majority" => [{ "bioguide_id" => "G000553", "position" => "Nay" }])
    other = EscapingTest::MEMBER.merge("bioguide_id" => "Z000002")
    built = build_site([member, other], [[adopt, doc], [table, doc.merge("positions" => doc["positions"].merge("Z000002" => "Yea"))]])
    page = built.fetch("/members/G000553/index.html")
    section = page[%r{<section aria-labelledby="resolutions-h".*?</section>}m]
    refute_nil section
    assert_includes section, %(<a class="link" href="/bills/119/hres-189/">H.Res. 189</a> · Censuring &quot;A&quot; &lt;b&gt; &amp; O&#39;B)
    refute_includes section, "<b>"
    rows = section.scan(%r{<li class="small">(.*?)</li>}m).flatten
    assert_equal 2, rows.size
    assert_includes rows[0], %(March 5, 2025</span> · <a class="link" href="/votes/119/house/1/60/">On Motion to Table</a>: Failed)
    assert_includes rows[1], %(<a class="link" href="/votes/119/house/1/62/">On Agreeing to the Resolution</a>: Passed)
    assert_includes section, %(<a class="link" href="/how/censure/">How censure works</a>)
    refute_includes built.fetch("/members/Z000002/index.html"), "resolutions-h"
  end
end

class MemberChartsTest < Minitest::Test
  include SiteBuild

  def bill(area, n = 1) = { "bill_id" => "119-hr-#{n}", "measure_label" => "H.R. #{n}", "title" => "Bill #{n}", "policy_area" => area }

  def test_areas_sort_most_first_with_unassigned_last
    bills = [bill("Health"), bill("Taxation"), bill(nil), bill("Health"), bill(""), bill("Agriculture and Food")]
    areas = Yan.member_areas(bills)
    assert_equal ["Health", "Agriculture and Food", "Taxation", "Not yet assigned"], areas["shown"].map { |a| a["area"] }
    assert_equal [2, 1, 1, 2], areas["shown"].map { |a| a["count"] }
    assert_equal [100.0, 50.0, 50.0, 100.0], areas["shown"].map { |a| a["pct"] }
    assert_empty areas["more"]
    # Each bill carries its row's filter value.
    assert_equal %w[health taxation not-yet-assigned health not-yet-assigned agriculture-and-food], bills.map { |b| b["area_slug"] }
    assert_nil Yan.member_areas([])
    assert_nil Yan.member_areas(nil)
  end

  def test_areas_fold_only_when_more_than_two_are_left
    ten = (1..10).map { |i| bill("Area #{format("%02d", i)}") }
    assert_equal [10, 0], Yan.member_areas(ten, 8).values_at("shown", "more").map(&:size)
    eleven = ten + [bill("Area 11")]
    assert_equal [8, 3], Yan.member_areas(eleven, 8).values_at("shown", "more").map(&:size)
  end

  def vote_area(area, kind = "policy_area", n = 1) = { "area" => area, "area_kind" => kind, "roll_calls" => n }

  def test_vote_areas_take_the_congress_asked_for_link_each_row_and_put_unassigned_last
    groups = [
      { "congress" => 120, "areas" => [vote_area("Health")] },
      { "congress" => 119, "areas" => [
        vote_area("Not yet assigned by CRS", "unassigned", 9), vote_area("Rules for floor debate", "rules", 8),
        vote_area("Health", "policy_area", 5), vote_area("Nominations", "nominations", 4),
        vote_area("Taxation", "policy_area", 2)
      ] }
    ]
    areas = Yan.member_vote_areas(groups, 119, %w[health])
    assert_equal ["Rules for floor debate", "Health", "Nominations", "Taxation", "Not yet assigned by CRS"],
                 areas["shown"].map { |a| a["area"] }
    # Taxation has no page here, and the unassigned row has nowhere to go.
    assert_equal ["/how/dictionary/#rule", "/policy-areas/health/", "/how/dictionary/#nomination", nil, nil],
                 areas["shown"].map { |a| a["url"] }
    assert_empty areas["more"]
    assert areas["has_rules"]
    assert areas["has_nominations"]
    refute Yan.member_vote_areas(groups, 120, %w[health])["has_rules"]
    assert_nil Yan.member_vote_areas(groups, 118, %w[health])
    assert_nil Yan.member_vote_areas([{ "congress" => 119, "areas" => [] }], 119, [])
    assert_nil Yan.member_vote_areas(nil, 119, [])
  end

  def test_agreement_takes_the_congress_asked_for_names_each_colleague_and_drops_unknown_ones
    counts = { "both_voted" => 8, "same_votes" => 6, "different_votes" => 2, "same_votes_pct" => 75.0 }
    groups = [
      { "congress" => 120, "colleagues" => [counts.merge("bioguide_id" => "C3")] },
      { "congress" => 119, "colleagues" => [counts.merge("bioguide_id" => "C3"), counts.merge("bioguide_id" => "Z9")] }
    ]
    by_id = { "C3" => { "name" => "Sen. C", "party" => "R", "url" => "/members/C3/" } }
    rows = Yan.member_agreement(groups, 119, by_id)
    assert_equal [counts.merge("bioguide_id" => "C3", "name" => "Sen. C", "party" => "R", "url" => "/members/C3/")],
                 rows
    assert_nil Yan.member_agreement(groups, 118, by_id)
    assert_nil Yan.member_agreement([{ "congress" => 119, "colleagues" => [counts.merge("bioguide_id" => "Z9")] }],
                                    119, by_id)
    assert_nil Yan.member_agreement(nil, 119, by_id)
  end

  def test_vote_areas_fold_only_when_more_than_two_are_left
    eleven = [{ "congress" => 119, "areas" => (1..11).map { |i| vote_area("Area #{i}") } }]
    assert_equal [8, 3], Yan.member_vote_areas(eleven, 119, [], 8).values_at("shown", "more").map(&:size)
    ten = [{ "congress" => 119, "areas" => (1..10).map { |i| vote_area("Area #{i}") } }]
    assert_equal [10, 0], Yan.member_vote_areas(ten, 119, [], 8).values_at("shown", "more").map(&:size)
  end

  def test_area_slug
    assert_equal "armed-forces-and-national-security", Yan.area_slug("Armed Forces and National Security")
    assert_equal "a-b-c", Yan.area_slug(%(A & "B" <c>))
  end

  def test_months_span_the_chamber_and_count_cast_and_missed
    votes = [
      { "chamber" => "house", "congress" => 119, "vote_date" => "2025-07-30" },
      { "chamber" => "house", "congress" => 119, "vote_date" => "2025-10-01" },
      { "chamber" => "senate", "congress" => 119, "vote_date" => "2025-09-02" }
    ]
    months = Yan.chamber_months(votes)
    assert_equal %w[2025-07 2025-08 2025-09 2025-10], months[["house", 119]]
    assert_equal %w[2025-09], months[["senate", 119]]

    list = [{ "vote" => votes[0], "position" => "Yea" }, { "vote" => votes[0], "position" => "Not Voting" },
            { "vote" => votes[0], "position" => "Present" }, { "vote" => votes[1], "position" => "Nay" }]
    mo = Yan.member_months(list, months[["house", 119]])
    assert_equal [[2, 1], [0, 0], [0, 0], [1, 0]], mo["months"].map { |r| [r["cast"], r["missed"]] }
    assert_equal [66.7, 33.3], mo["months"].first.values_at("cast_pct", "missed_pct")
    assert_equal ["July 2025", "Oct. 2025"], mo.values_at("first", "last")
    # The first month names its year; the rest show an initial.
    assert_equal [2025, nil, nil, nil], mo["months"].map { |r| r["year"] }
    assert_equal %w[J A S O], mo["months"].map { |r| r["initial"] }
    assert_nil Yan.member_months([], months[["house", 119]])
    assert_nil Yan.member_months(list, nil)
  end

  def test_months_cross_a_new_year_and_label_january
    votes = [{ "chamber" => "senate", "congress" => 119, "vote_date" => "2025-12-18" },
             { "chamber" => "senate", "congress" => 119, "vote_date" => "2026-02-02" }]
    months = Yan.chamber_months(votes)[["senate", 119]]
    assert_equal %w[2025-12 2026-01 2026-02], months
    mo = Yan.member_months(votes.map { |v| { "vote" => v, "position" => "Yea" } }, months)
    assert_equal [2025, 2026, nil], mo["months"].map { |r| r["year"] }
    assert_equal ["Dec. 2025", "Feb. 2026"], mo.values_at("first", "last")
  end

  def test_majority_months_count_yea_or_nay_votes_where_the_caucus_had_a_majority
    votes = [{ "chamber" => "house", "congress" => 119, "vote_date" => "2025-07-30" },
             { "chamber" => "house", "congress" => 119, "vote_date" => "2025-09-10" }]
    months = %w[2025-07 2025-08 2025-09]
    list = [
      { "vote" => votes[0], "position" => "Yea", "against" => false, "majority" => "Yea" },
      { "vote" => votes[0], "position" => "Nay", "against" => false, "majority" => "Nay" },
      { "vote" => votes[0], "position" => "No", "against" => true, "majority" => "Aye" },
      # Not counted: no Yea or Nay, or no caucus majority (a tie).
      { "vote" => votes[0], "position" => "Not Voting", "against" => false, "majority" => "Yea" },
      { "vote" => votes[0], "position" => "Present", "against" => false, "majority" => "Yea" },
      { "vote" => votes[0], "position" => "Yea", "against" => false, "majority" => nil },
      { "vote" => votes[1], "position" => "Guilty", "against" => true, "majority" => "Not Guilty" }
    ]
    mo = Yan.member_majority_months(list, months)
    assert_equal [[2, 1, 3], [0, 0, 0], [0, 1, 1]], mo["months"].map { |r| r.values_at("with", "against", "total") }
    # Each month is shown in full; an empty month is 0 and 0.
    assert_equal [[66.7, 33.3], [0.0, 0.0], [0.0, 100.0]], mo["months"].map { |r| r.values_at("with_pct", "against_pct") }
    assert_equal ["July 2025", "Sept. 2025"], mo.values_at("first", "last")
    assert_equal [2025, nil, nil], mo["months"].map { |r| r["year"] }
    assert_equal %w[J A S], mo["months"].map { |r| r["initial"] }
  end

  def test_majority_months_keep_a_sliver_for_one_vote_against_many
    vote = { "chamber" => "house", "congress" => 119, "vote_date" => "2025-07-30" }
    list = Array.new(2000) { { "vote" => vote, "position" => "Yea", "against" => false, "majority" => "Yea" } }
    list << { "vote" => vote, "position" => "Nay", "against" => true, "majority" => "Yea" }
    row = Yan.member_majority_months(list, %w[2025-07])["months"].first
    assert_equal [99.9, 0.1], row.values_at("with_pct", "against_pct")
  end

  def test_majority_months_nil_without_any_counted_vote
    vote = { "chamber" => "senate", "congress" => 119, "vote_date" => "2025-07-30" }
    only_missed = [{ "vote" => vote, "position" => "Not Voting", "against" => false, "majority" => "Yea" }]
    assert_nil Yan.member_majority_months(only_missed, %w[2025-07])
    assert_nil Yan.member_majority_months([], %w[2025-07])
    assert_nil Yan.member_majority_months([{ "vote" => vote, "position" => "Yea", "majority" => "Yea" }], nil)
  end

  def test_medians_count_only_members_with_roll_calls_in_that_congress
    members = [
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 10, "missed_votes_pct" => 1.0, "with_party_majority_pct" => 90.0 },
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 10, "missed_votes_pct" => 2.0, "with_party_majority_pct" => nil },
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 10, "missed_votes_pct" => 5.5, "with_party_majority_pct" => 95.0 },
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 0, "missed_votes_pct" => 0.0 },
      { "chamber" => "house", "last_congress" => 118, "roll_calls" => 10, "missed_votes_pct" => 50.0 }
    ]
    m = Yan.chamber_medians(members, 119)
    assert_equal({ "name" => "House", "members" => 3, "missed_votes_pct" => 2.0, "with_party_majority_pct" => 92.5 }, m["house"])
    assert_nil m["senate"]["missed_votes_pct"]
  end

  def test_medians_leave_out_members_under_a_tenth_of_the_chambers_most_roll_calls
    house = [[95, 1.0], [10, 3.0], [9, 80.0]].map do |n, pct|
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => n, "missed_votes_pct" => pct, "with_party_majority_pct" => 100.0 - pct }
    end
    # The minimum is per chamber, and the most is from this Congress only.
    senate = [{ "chamber" => "senate", "last_congress" => 119, "roll_calls" => 1, "missed_votes_pct" => 4.0 },
              { "chamber" => "senate", "last_congress" => 118, "roll_calls" => 900, "missed_votes_pct" => 50.0 }]
    m = Yan.chamber_medians(house + senate, 119)
    assert_equal({ "name" => "House", "members" => 2, "missed_votes_pct" => 2.0, "with_party_majority_pct" => 98.0 }, m["house"])
    assert_equal 1, m["senate"]["members"]
    # Exactly a tenth counts.
    house.first["roll_calls"] = 100
    assert_equal 2, Yan.chamber_medians(house, 119)["house"]["members"]
  end

  # A returning member on 120th roll calls before congress-legislators lists their new term.
  def test_medians_count_a_member_with_roll_calls_but_no_term_dates
    members = [
      { "chamber" => "house", "last_congress" => 120, "served_in_congress" => true, "roll_calls" => 4, "missed_votes_pct" => 0.0 },
      { "chamber" => "house", "last_congress" => 120, "served_in_congress" => false, "served_from" => nil,
        "roll_calls" => 4, "missed_votes_pct" => 50.0 }
    ]
    m = Yan.chamber_medians(members, 120)
    assert_equal 2, m["house"]["members"]
    assert_equal 25.0, m["house"]["missed_votes_pct"]
  end

  def report_card_member(id, roll_calls, missed, bills, chamber: "house", congress: 119, cross: nil)
    { "bioguide_id" => id, "chamber" => chamber, "last_congress" => congress, "roll_calls" => roll_calls,
      "missed_votes_pct" => missed, "with_party_majority_pct" => 90.0, "bills_sponsored" => bills,
      "cross_party_cosponsors_pct" => cross }
  end

  def report_card_cell(cards, chamber, id, key)
    row = cards[chamber]["rows"].find { |r| r["member"]["bioguide_id"] == id }
    row["cells"][Yan::REPORT_CARD_MEASURES.index { |m| m["key"] == key }]
  end

  def test_report_cards_rank_highest_first_and_share_ties
    members = [
      report_card_member("A", 100, 2.0, 5, cross: 10.0),
      report_card_member("B", 100, 7.5, 5),
      report_card_member("C", 100, 1.0, 9, cross: 30.0),
      report_card_member("D", 100, 2.0, 0, cross: 10.0)
    ]
    cards = Yan.report_cards(members, 119)
    assert_equal({ "value" => 7.5, "rank" => 1, "tied" => false }, report_card_cell(cards, "house", "B", "missed_votes_pct"))
    assert_equal({ "value" => 2.0, "rank" => 2, "tied" => true }, report_card_cell(cards, "house", "A", "missed_votes_pct"))
    assert_equal({ "value" => 2.0, "rank" => 2, "tied" => true }, report_card_cell(cards, "house", "D", "missed_votes_pct"))
    assert_equal 4, report_card_cell(cards, "house", "C", "missed_votes_pct")["rank"]
    # After two members tied for 2nd, the next is 4th; a zero is ranked like any count.
    assert_equal 1, report_card_cell(cards, "house", "C", "bills_sponsored")["rank"]
    assert_equal 4, report_card_cell(cards, "house", "D", "bills_sponsored")["rank"]
    # No value (no cosponsors): listed with no rank, and not counted in out_of.
    assert_equal({ "value" => nil }, report_card_cell(cards, "house", "B", "cross_party_cosponsors_pct"))
    assert_equal 3, cards["house"]["out_of"][Yan::REPORT_CARD_MEASURES.index { |m| m["key"] == "cross_party_cosponsors_pct" }]
    assert_equal 4, cards["house"]["out_of"].first
    assert_equal 0, cards["house"]["unranked"]
    assert_empty cards["senate"]["rows"]
  end

  def test_report_cards_list_members_under_the_minimum_without_ranking_them
    members = [
      report_card_member("A", 100, 2.0, 5),
      report_card_member("B", 100, 1.0, 3),
      # Under a tenth of the most roll calls: listed, not ranked, and not counted.
      report_card_member("N", 9, 50.0, 1),
      # No roll calls, or a different Congress: not listed.
      report_card_member("Z", 0, 0.0, 0),
      report_card_member("O", 100, 3.0, 2, congress: 118),
      report_card_member("S", 50, 4.0, 2, chamber: "senate")
    ]
    cards = Yan.report_cards(members, 119)
    assert_equal %w[A B N], cards["house"]["rows"].map { |r| r["member"]["bioguide_id"] }
    n = cards["house"]["rows"].last
    refute n["ranked"]
    assert_equal({ "value" => 50.0 }, n["cells"].first)
    assert_equal 1, report_card_cell(cards, "house", "A", "missed_votes_pct")["rank"]
    assert_equal 2, cards["house"]["out_of"].first
    assert_equal 1, cards["house"]["unranked"]
    assert_equal 1, report_card_cell(cards, "senate", "S", "missed_votes_pct")["rank"]
  end

  def test_report_cards_page_shows_counts_ranks_and_blanks
    stats = { "roll_calls" => 10, "votes_cast" => 9, "missed_votes" => 1, "missed_votes_pct" => 10.0,
              "party_majority_votes" => 9, "with_party_majority_pct" => 88.9 }
    jane = EscapingTest::MEMBER.merge(stats, "member_label" => %q(Doe "JJ" (R-AL-4)), "bills_sponsored" => 3,
                                      "bills_past_committee" => 1, "bills_passed_one_chamber" => 1,
                                      "bills_became_law" => 0, "cross_party_cosponsors_pct" => nil)
    # Left office; no sponsored list fetched yet.
    ann = EscapingTest::MEMBER.merge(stats, "bioguide_id" => "Z000002", "last_name" => "Ames", "member_label" => "Ames (R-AL-5)",
                                     "missed_votes_pct" => 0.0, "is_current" => false, "served_to" => "2025-06-30")
    html = build_site([jane, ann], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html")["/members/report-cards/index.html"]
    rows = html.scan(%r{<tr data-row.*?</tr>}m)
    assert_equal 2, rows.size
    ames, doe = rows
    assert_includes doe, "Doe &quot;JJ&quot; (R-AL-4)"
    assert_includes doe, %(10.0%<br><span class="small muted rank">1st of 2</span>)
    assert_includes doe, %(88.9%<br><span class="small muted rank">tied 1st of 2</span>)
    assert_includes doe, %(3<br><span class="small muted rank">1st of 1</span>)
    assert_includes doe, %(0<br><span class="small muted rank">1st of 1</span>)
    assert_includes doe, %(aria-label="Not available")
    assert_includes ames, "Served until June 30, 2025"
    assert_includes ames, %(0.0%<br><span class="small muted rank">2nd of 2</span>)
    assert_equal 5, ames.scan(%(aria-label="Not available")).size
    assert_includes html, "No roll calls yet in the 119th Congress."
  end

  def test_member_report_card_labels_a_row_with_its_ranks
    members = [
      report_card_member("A", 100, 2.0, 5, cross: 10.0),
      report_card_member("B", 100, 7.5, 5),
      report_card_member("N", 9, 50.0, 1)
    ]
    cards = Yan.report_cards(members, 119)
    house = cards["house"]
    a = Yan.member_report_card(house, house["rows"][0])
    assert_equal "House", a["chamber_name"]
    assert a["ranked"]
    assert_equal Yan::REPORT_CARD_MEASURES.size, a["items"].size
    assert_equal({ "label" => "Votes missed", "pct" => true, "value" => 2.0, "rank" => 2, "tied" => false, "out_of" => 2 },
                 a["items"].first)
    assert_equal({ "label" => "Bills introduced", "value" => 5, "rank" => 1, "tied" => true, "out_of" => 2 },
                 a["items"][2])
    # Under the minimum: counts, no ranks.
    n = Yan.member_report_card(house, house["rows"][2])
    refute n["ranked"]
    assert_equal({ "label" => "Votes missed", "pct" => true, "value" => 50.0, "out_of" => 2 }, n["items"].first)
  end

  def test_member_page_shows_report_card_ranks_and_blanks
    stats = { "roll_calls" => 10, "votes_cast" => 9, "missed_votes" => 1, "missed_votes_pct" => 10.0,
              "party_majority_votes" => 9, "with_party_majority_pct" => 88.9 }
    jane = EscapingTest::MEMBER.merge(stats, "bills_sponsored" => 3, "bills_past_committee" => 1,
                                      "bills_passed_one_chamber" => 1, "bills_became_law" => 0,
                                      "cross_party_cosponsors_pct" => nil)
    ann = EscapingTest::MEMBER.merge(stats, "bioguide_id" => "Z000002", "last_name" => "Ames", "missed_votes_pct" => 0.0)
    pages = build_site([jane, ann], [[EscapingTest::VOTE, EscapingTest::DOC]])
    html = pages.fetch("/members/Z000001/index.html")
    card = html[%r{<table class="roll nums report-card">.*?</table>}m]
    assert_includes card, "Rank in the House"
    assert_includes card, %(<th scope="row">Votes missed</th>\n      <td class="r">10.0%</td>\n      <td class="r">1st of 2</td>)
    assert_includes card, %(<td class="r">88.9%</td>\n      <td class="r">tied 1st of 2</td>)
    assert_includes card, %(<td class="r">3</td>\n      <td class="r">1st of 1</td>)
    assert_equal 1, card.scan(%(aria-label="Not available")).size
    assert_includes html, %(href="/members/report-cards/")
    refute_includes html, "Not ranked:"
  end

  def test_member_page_report_card_without_ranks_under_the_minimum
    stats = { "votes_cast" => 9, "missed_votes" => 1, "missed_votes_pct" => 10.0,
              "party_majority_votes" => 9, "with_party_majority_pct" => 88.9, "bills_sponsored" => 2 }
    # Under a tenth of the most roll calls in the chamber (Ames, 100).
    jane = EscapingTest::MEMBER.merge(stats, "roll_calls" => 9)
    ann = EscapingTest::MEMBER.merge(stats, "bioguide_id" => "Z000002", "last_name" => "Ames", "roll_calls" => 100)
    html = build_site([jane, ann], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/members/Z000001/index.html")
    card = html[%r{<table class="roll nums report-card">.*?</table>}m]
    assert_includes card, %(<td class="r">10.0%</td>\n      <td class="r"></td>)
    assert_includes card, %(<td class="r">2</td>\n      <td class="r"></td>)
    refute_match(/\d of \d/, card)
    assert_includes html, "Not ranked: fewer than a tenth as many roll calls as the House member with the most."
  end

  def test_member_page_shows_medians_months_and_area_filters
    member = EscapingTest::MEMBER.merge("roll_calls" => 1, "votes_cast" => 1, "missed_votes" => 0, "missed_votes_pct" => 0.0,
                                        "party_majority_votes" => 1, "with_party_majority_pct" => 0.0)
    bills = [bill(%(Arts & "Culture" <x>), 1), bill(nil, 2)]
    html = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]],
                      member_files: { "Z000001" => { "sponsored" => bills, "cosponsored" => [] } })
               .fetch("/members/Z000001/index.html")
    assert_includes html, %(<span class="med">House median: 0.0%</span>)
    assert_includes html, %(<span class="m-month" title="Jan. 2025: 1 cast, 0 missed">)
    # Plain text until filters.js makes it a button, so it's no dead control without JS.
    assert_includes html, %(<span class="m-area" data-button data-tab="area" data-value="arts-culture-x">)
    refute_includes html, %(<button type="button" data-tab="area" data-value="arts)
    assert_includes html, "<span>Arts &amp; &quot;Culture&quot; &lt;x&gt;</span>"
    # No recorded vote: each row is marked no-vote and leaves out its empty vote-link cell.
    assert_includes html, %(<li class="vrow no-vote" data-row data-area="arts-culture-x">)
    assert_includes html, %(<li class="vrow no-vote" data-row data-area="not-yet-assigned">)
    refute_match(%r{<li class="vrow no-vote"(?:(?!</li>).)*class="how"}m, html)
    assert_includes html, %(data-count data-noun="in the 119th Congress")
    # No cosponsored bills: no chart for them.
    assert_equal 1, html.scan('<div class="m-areas">').size
  end
end

# The party-majority basis and month charts on a member page, from vote files to
# the built page: an independent, a mid-Congress caucus change and a chamber switch.
class MemberMajorityTest < Minitest::Test
  include SiteBuild

  STATS = { "roll_calls" => 3, "votes_cast" => 3, "missed_votes" => 0, "missed_votes_pct" => 0.0,
            "party_majority_votes" => 3, "with_party_majority_pct" => 66.7 }.freeze

  def vote(roll, date, chamber = "house")
    EscapingTest::VOTE.merge("vote_id" => "#{chamber[0]}119-1-#{format("%04d", roll)}", "chamber" => chamber,
                             "roll_number" => roll, "vote_date" => date)
  end

  # A vote file where the D majority voted yes and the R majority no. As the
  # export does, "against" follows the caucus the member was in on the date.
  def doc(position, caucus, as_of: nil)
    against = position != { "D" => "Yea", "R" => "Nay" }.fetch(caucus)
    d = EscapingTest::DOC.merge(
      "positions" => { "Z000001" => position }, "caucus_majority_position" => { "D" => "yes", "R" => "no" },
      "against_party_majority" => against ? [{ "bioguide_id" => "Z000001", "position" => position }] : []
    )
    as_of ? d.merge("members_as_of_vote" => { "Z000001" => as_of }) : d
  end

  def page(member, votes)
    build_site([EscapingTest::MEMBER.merge(STATS).merge(member)], votes).fetch("/members/Z000001/index.html")
  end

  # "title" text of each column in the party-majority chart, oldest first.
  def majority_titles(html)
    html.scan(/<span class="m-month" title="([^"]*(?:with,|no such votes)[^"]*)">/).flatten
  end

  def test_an_independent_is_counted_and_named_by_caucus
    html = page({ "party" => "I", "caucus_party" => "D" },
                [[vote(1, "2025-01-03"), doc("Yea", "D")], [vote(2, "2025-03-04"), doc("Nay", "D")]])
    assert_includes html, "Yea or Nay votes where the Democratic caucus had a majority"
    assert_includes html, ">Voted with caucus majority by month</h3>"
    assert_equal ["Jan. 2025: 1 with, 0 against (100.0% with)", "Feb. 2025: no such votes",
                  "March 2025: 0 with, 1 against (0.0% with)"], majority_titles(html)
    assert_match(%r{<th scope="row">Feb. 2025</th><td class="r">0</td><td class="r">0</td><td class="r">0</td><td class="r">—</td>}, html)
    assert_includes html, "D majority voted Yea"
  end

  def test_a_party_member_reads_as_the_party
    html = page({}, [[vote(1, "2025-01-03"), doc("Nay", "R")]])
    assert_includes html, "Yea or Nay votes where the party had a majority"
    assert_includes html, ">Voted with party majority by month</h3>"
  end

  def test_each_vote_counts_by_the_caucus_held_on_its_date
    earlier = { "chamber" => "house", "state" => "AL", "district" => 4, "party" => "R", "caucus_party" => "R" }
    html = page({ "party" => "I", "caucus_party" => "D" },
                [[vote(2, "2025-02-04"), doc("Yea", "D")], [vote(1, "2025-01-03"), doc("Nay", "R", as_of: earlier)]])
    assert_equal ["Jan. 2025: 1 with, 0 against (100.0% with)", "Feb. 2025: 1 with, 0 against (100.0% with)"],
                 majority_titles(html)
    assert_includes html, "R majority voted Nay"
    assert_includes html, "D majority voted Yea"
    # The caucus changed during the Congress, so the tile names neither.
    assert_includes html, "Yea or Nay votes where the caucus they belonged to at the time had a majority"
  end

  # An independent whose only caucus this Congress differs from their current one (the
  # current record changed after their last vote) is named by the caucus on their votes.
  def test_an_independent_is_named_by_the_caucus_on_their_votes
    earlier = { "chamber" => "house", "state" => "AL", "district" => 4, "party" => "I", "caucus_party" => "R" }
    html = page({ "party" => "I", "caucus_party" => "D" }, [[vote(1, "2025-01-03"), doc("Nay", "R", as_of: earlier)]])
    assert_includes html, "Yea or Nay votes where the Republican caucus had a majority"
  end

  def test_month_charts_count_both_chambers_after_a_switch
    html = page({ "chamber" => "senate", "district" => nil },
                [[vote(1, "2025-03-04", "senate"), doc("Nay", "R")], [vote(1, "2025-01-03"), doc("Nay", "R")]])
    assert_equal ["Jan. 2025: 1 with, 0 against (100.0% with)", "Feb. 2025: no such votes",
                  "March 2025: 1 with, 0 against (100.0% with)"], majority_titles(html)
    assert_includes html, %(title="Jan. 2025: 1 cast, 0 missed")
    assert_includes html, %(title="March 2025: 1 cast, 0 missed")
  end
end

# A member page's Activity feed (Yan.member_activity, member_activity.html).
class MemberActivityTest < Minitest::Test
  include SiteBuild

  def pos(date, against: false, id: date)
    { "vote" => { "vote_id" => id, "vote_date" => date }, "position" => "Yea", "against" => against }
  end

  def bill(label, introduced, cosponsored = nil)
    { "measure_label" => label, "introduced_date" => introduced, "cosponsored_date" => cosponsored }
  end

  def rows(week) = week["rows"].map { |r| [r["date"], r["kinds"]] }

  def test_votes_and_bills_by_week_newest_first
    weeks = Yan.member_activity(
      [pos("2026-12-16", id: "b"), pos("2026-12-16", id: "a", against: true), pos("2026-12-08")],
      [bill("H.R. 1", "2026-12-16")],
      [bill("H.R. 2", "2026-11-01", "2026-12-17"), bill("H.R. 3", "2026-12-01")] # no date yet: left out
    )
    assert_equal %w[2026-12-14 2026-12-07], weeks.map { |w| w["week"] }
    assert_equal "Week of Dec. 14, 2026", weeks[0]["label"]
    # Newest day first; on one day votes in record order, then introduced.
    assert_equal [%w[2026-12-17 cosponsored], %w[2026-12-16 vote], ["2026-12-16", "vote against"], %w[2026-12-16 introduced]],
                 rows(weeks[0])
    assert_equal %w[b a], weeks[0]["rows"][1..2].map { |r| r["vote"]["vote_id"] }
    assert_equal "2 votes · 1 introduced · 1 cosponsored", weeks[0]["counts"]
    assert_equal "1 vote", weeks[1]["counts"]
    assert(weeks.all? { |w| w["recent"] })
  end

  # Past the latest ACTIVITY_WEEKS weeks with activity, a week lists only its votes
  # against majority, and a week with none of those is left out.
  def test_older_weeks_keep_only_votes_against_majority
    recent = (0...Yan::ACTIVITY_WEEKS).map { |i| pos((Date.new(2026, 12, 16) - 7 * i).to_s) }
    older = [pos("2026-09-02", against: true), pos("2026-09-01"), pos("2026-08-25")]
    weeks = Yan.member_activity(recent + older, [bill("H.R. 9", "2026-09-03")], [])
    assert_equal Yan::ACTIVITY_WEEKS + 1, weeks.size
    old = weeks.last
    assert_equal ["2026-08-31", false], [old["week"], old["recent"]]
    assert_equal [["2026-09-02", "vote against"]], rows(old)
    assert_equal "1 vote against majority", old["counts"]
  end

  def test_majority_basis_names_the_caucus_on_counted_votes
    ind = { "party" => "I", "caucus_party" => "D" }
    counted = ->(c) { { "caucus" => c, "majority" => "Yea" } }
    assert_equal "the party", Yan.majority_basis({ "party" => "R" }, [counted.("R")])
    assert_equal "the Republican caucus", Yan.majority_basis(ind, [counted.("R"), counted.("R")])
    # A vote where the caucus had no majority doesn't count toward the name.
    assert_equal "the Democratic caucus", Yan.majority_basis(ind, [{ "caucus" => "R", "majority" => nil }])
    assert_equal "the caucus they belonged to at the time", Yan.majority_basis(ind, [counted.("R"), counted.("D")])
    assert_equal "the party", Yan.majority_basis({ "party" => "I", "caucus_party" => nil }, [])
  end

  def test_no_activity_lists_no_weeks
    assert_equal [], Yan.member_activity([], [], [bill("H.R. 2", "2026-11-01")])
  end

  def test_page_lists_the_feed_above_the_bill_lists
    b = MemberCosponsoredTest::BILL.merge("cosponsored_date" => "2025-01-03")
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                      member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [b] } })
           .fetch("/members/Z000001/index.html")
    section = html[%r{<section aria-labelledby="activity-h".*?</section>}m]
    assert_operator html.index('aria-labelledby="activity-h"'), :<, html.index('aria-labelledby="cosponsored-h"')
    assert_includes section, %(<h3 class="act-week-h nums"><span>Week of Dec. 30, 2024</span> <span class="muted" data-week-counts>1 vote · 1 cosponsored</span></h3>)
    # The fixture's member voted against their party's majority.
    assert_includes section, %(<li data-act data-kind="vote against">)
    assert_includes section, %(<li data-act data-kind="cosponsored">)
    assert_includes section, "Jan. 3, 2025 · Cosponsored"
    assert_includes section, %(<a class="t headline-link" href="#{b["congress_gov_url"]}">A bill to rename a post office</a>)
    assert_includes section, "Cosponsorship dates are from GovInfo"
    assert_includes html, %(<script src="/assets/js/member-activity.js" defer></script>)
  end
end

# The service line and Congressional Directory biography on member pages.
class MemberBioTest < Minitest::Test
  include SiteBuild

  BIO = {
    "edition" => "CDIR-2026-02-20", "date_issued" => "2026-02-20",
    "opening" => %q(of "Oak" <town>, CA; born in O'Fallon & Co, MO, May 1, 1970),
    "education" => "B.A., Example College, 1992", "professional_history" => "teacher, 1992-2000",
    "military_service" => nil
  }.freeze

  def service(fields) = Yan.service_line({ "chamber" => "house", "is_current" => true,
                                           "chamber_first_term_start" => "2021-01-03" }.merge(fields))

  def test_service_line_counts_terms_in_words_through_ninth
    assert_equal "Serving a third term in the House; first term began in 2021.", service("chamber_terms" => 3)
    assert_equal "Serving an eighth term in the House; first term began in 2021.", service("chamber_terms" => 8)
    assert_equal "Serving a 10th term in the House; first term began in 2021.", service("chamber_terms" => 10)
    assert_equal "Serving an 11th term in the House; first term began in 2021.", service("chamber_terms" => 11)
    assert_equal "Serving an 18th term in the House; first term began in 2021.", service("chamber_terms" => 18)
    assert_equal "Serving a 21st term in the House; first term began in 2021.", service("chamber_terms" => 21)
  end

  def test_service_line_for_former_members_and_the_other_chamber
    assert_equal "Served 1 term in the House; first term began in 2021.",
                 service("chamber_terms" => 1, "is_current" => false)
    assert_equal "Serving a second term in the Senate; first term began in 2021. Also served in the House, 2013–2019.",
                 service("chamber" => "senate", "chamber_terms" => 2, "other_chamber_from_year" => 2013, "other_chamber_to_year" => 2019)
    assert_includes service("chamber_terms" => 2, "other_chamber_from_year" => 2019, "other_chamber_to_year" => 2019),
                    "Also served in the Senate, 2019."
    assert_nil service("chamber_terms" => nil)
  end

  def test_bio_keeps_fields_it_has_and_links_the_edition
    bio = Yan.member_bio(BIO)
    assert_equal %q(Of "Oak" <town>, CA; born in O'Fallon & Co, MO, May 1, 1970.), bio["opening"]
    assert_equal %w[Education Career], bio["rows"].map { |r| r["label"] }
    assert_equal "https://www.govinfo.gov/app/details/CDIR-2026-02-20", bio["source_url"]
    assert_nil Yan.member_bio(nil)
  end

  def test_member_page_shows_service_line_and_escaped_bio
    member = EscapingTest::MEMBER.merge("chamber_terms" => 3, "chamber_first_term_start" => "2021-01-03")
    pages = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       member_files: { "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "bio" => BIO } })
    html = pages.fetch("/members/Z000001/index.html")
    assert_includes html, "Serving a third term in the House; first term began in 2021."
    assert_includes html, %(<h2 id="bio-h" class="kicker soft">Before Congress</h2>)
    assert_includes html, "<p>Of &quot;Oak&quot; &lt;town&gt;, CA; born in O&#39;Fallon &amp; Co, MO, May 1, 1970.</p>"
    assert_includes html, "<div><dt>Career</dt><dd>teacher, 1992-2000</dd></div>"
    refute_includes html, "<dt>Military service</dt>"
    assert_includes html, %(<a class="link" href="https://www.govinfo.gov/app/details/CDIR-2026-02-20">Congressional Directory</a>, Feb. 20, 2026 edition.)
  end

  def test_member_page_without_a_bio_has_no_section
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       member_files: { "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "bio" => nil } })
    refute_includes pages.fetch("/members/Z000001/index.html"), "Before Congress"
  end
end

# Who leads each chamber: the block on /members/ and the line on member pages.
class LeadershipTest < Minitest::Test
  include SiteBuild

  def leader(id, chamber, *titles)
    { "bioguide_id" => id, "chamber" => chamber,
      "leadership_roles" => titles.map { |t| { "title" => t, "chamber" => chamber, "start" => "2025-01-03" } } }
  end

  def test_chamber_leaders_in_post_order_house_first
    leaders = Yan.chamber_leaders([
      leader("S1", "senate", "Senate Minority Whip"),
      leader("H2", "house", "House Majority Leader"),
      leader("H1", "house", "Speaker of the House"),
      leader("S2", "senate", "President Pro Tempore of the Senate", "Senate Republican Conference Chair"),
      { "bioguide_id" => "N1", "chamber" => "house", "leadership_roles" => nil },
      { "bioguide_id" => "N2", "chamber" => "house" }
    ])
    assert_equal %w[house senate], leaders.map { |c| c["chamber"] }
    assert_equal %w[House Senate], leaders.map { |c| c["name"] }
    rows = leaders.map { |c| c["rows"].map { |r| [r["label"], r["member"]["bioguide_id"]] } }
    # Posts no one holds are left out; party conference posts aren't listed here.
    assert_equal [[%w[Speaker H1], ["Majority leader", "H2"]],
                  [["President pro tempore", "S2"], ["Minority whip", "S1"]]], rows
  end

  def test_chamber_leaders_leave_out_a_chamber_with_none_and_nil_with_none_at_all
    assert_equal %w[senate], Yan.chamber_leaders([leader("S1", "senate", "Senate Majority Leader")]).map { |c| c["chamber"] }
    assert_nil Yan.chamber_leaders([leader("H1", "house", "House Democratic Caucus Chair"), { "bioguide_id" => "N1" }])
  end

  def leaders_block(html) = html[%r{<section class="leaders".*?</section>}m]

  # On /members/, ahead of the filters, with no data-rows: the list's
  # filters (status "current" by default) would hide them.
  def test_members_page_lists_leaders_and_member_page_shows_roles
    member = EscapingTest::MEMBER.merge(
      "leadership_roles" => [{ "title" => "Speaker of the House", "chamber" => "house", "start" => "2025-01-03" },
                             { "title" => "House Example Caucus Chair", "chamber" => "house", "start" => "2025-06-02" }]
    )
    pages = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]])
    list = pages.fetch("/members/index.html")
    block = leaders_block(list)
    assert_includes block, %(<h2 id="leaders-h" class="module-h">Who leads each chamber</h2>)
    assert_includes block, %(<div><dt>Speaker</dt><dd><a class="link" href="/members/Z000001/">Jane &quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe</a> <span class="small soft nums">(R-AL-4)</span></dd></div>)
    refute_includes block, "House Example Caucus Chair"
    refute_includes block, "data-row"
    assert_operator list.index(block), :<, list.index('<section class="filters"')
    profile = pages.fetch("/members/Z000001/index.html")
    assert_includes profile, %(<p class="term nums leader-role">Speaker of the House since Jan. 3, 2025</p>)
    assert_includes profile, %(<p class="term nums leader-role">House Example Caucus Chair since June 2, 2025</p>)
  end

  def test_members_page_names_a_leader_with_no_member_page_without_a_link
    speaker = { "title" => "Speaker of the House", "chamber" => "house", "start" => "2025-01-03" }
    leader = EscapingTest::MEMBER.merge("bioguide_id" => "Z000009", "official_full_name" => "New Leader",
                                        "leadership_roles" => [speaker])
    block = leaders_block(build_site([EscapingTest::MEMBER, leader], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/members/index.html"))
    assert_includes block, %(<div><dt>Speaker</dt><dd>New Leader <span class="small soft nums">(R-AL-4)</span></dd></div>)
    refute_includes block, %(href="/members/Z000009/")
  end

  def test_no_module_or_line_without_roles
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes pages.fetch("/members/index.html"), "Who leads each chamber"
    refute_includes pages.fetch("/members/Z000001/index.html"), "leader-role"
  end
end

# A member page's groups: each shows only when it holds a section, and the
# contact group names the district or the state.
class MemberGroupsTest < Minitest::Test
  include SiteBuild

  # A senator with a phone number only, and a representative with no links beyond Bioguide.
  SENATOR = {
    "bioguide_id" => "S000001", "first_name" => "Sam", "last_name" => "Senn", "party" => "D", "caucus_party" => "D",
    "chamber" => "senate", "state" => "AL", "district" => nil, "is_current" => true, "is_voting_member" => true,
    "phone" => "202-224-0000"
  }.freeze
  BARE = EscapingTest::MEMBER.slice("party", "caucus_party", "chamber", "state", "is_current", "is_voting_member")
                             .merge("bioguide_id" => "N000001", "first_name" => "Ned", "last_name" => "Noe",
                                    "district" => 5).freeze
  HOUSE_DOC = EscapingTest::DOC.merge("positions" => { "Z000001" => "Nay", "N000001" => "Nay" },
                                      "party_totals" => { "R" => { "no" => 2 } })
  SENATE_VOTE = EscapingTest::VOTE.merge("vote_id" => "s119-1-0001", "chamber" => "senate")
  SENATE_DOC = EscapingTest::DOC.merge("positions" => { "S000001" => "Yea" }, "party_totals" => { "D" => { "yes" => 1 } },
                                       "caucus_majority_position" => { "D" => "yes" }, "against_party_majority" => [])

  def build
    committee = { "committee_id" => "HSZZ", "name" => "House Committee on Zz", "chamber" => "house",
                  "parent_committee_id" => nil, "parent_name" => nil, "side" => "majority", "rank" => 1, "title" => nil }
    files = {
      "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "committees" => [committee] },
      "S000001" => { "sponsored" => nil, "cosponsored" => [] },
      "N000001" => { "sponsored" => nil, "cosponsored" => nil }
    }
    build_site([EscapingTest::MEMBER, SENATOR, BARE], [[EscapingTest::VOTE, HOUSE_DOC], [SENATE_VOTE, SENATE_DOC]],
               member_files: files)
  end

  def test_each_group_shows_only_with_a_section_in_it
    pages = build
    rep = pages.fetch("/members/Z000001/index.html")
    senator = pages.fetch("/members/S000001/index.html")
    bare = pages.fetch("/members/N000001/index.html")

    assert_includes rep, %(<p id="part-contact-h" class="group-h">Contact and district</p>)
    assert_includes senator, %(<p id="part-contact-h" class="group-h">Contact and state</p>)
    # Every member has a Bioguide ID, so the group always holds at least that link.
    assert_includes bare, %(<p id="part-contact-h" class="group-h">Contact and district</p>)
    assert_includes bare, "Bioguide entry"

    # Bills: only once a list is fetched, here the senator's empty cosponsored list.
    assert_includes senator, 'id="part-bills-h"'
    refute_includes rep, "part-bills-h"

    # Background: the representative's committees; nothing for the others.
    assert_includes rep, 'id="part-background-h"'
    refute_includes senator, "part-background-h"
    refute_includes bare, "part-background-h"

    # The voting record always shows: its activity list says when it's empty.
    [rep, senator, bare].each { |page| assert_includes page, 'id="part-record-h"' }
  end

  # The "On this page" row links the same groups, in page order, by the ids
  # the groups carry.
  def test_the_jump_row_links_each_group_the_page_has
    pages = build
    {
      "Z000001" => [%w[voting-record Voting\ record], %w[contact Contact\ and\ district], %w[background Background]],
      "S000001" => [%w[voting-record Voting\ record], %w[contact Contact\ and\ state], %w[bills Bills]],
      "N000001" => [%w[voting-record Voting\ record], %w[contact Contact\ and\ district]]
    }.each do |id, groups|
      page = pages.fetch("/members/#{id}/index.html")
      nav = page[%r{<nav class="jumpnav small" aria-label="On this page" data-jumpnav data-pagefind-ignore>.*?</nav>}m]
      refute_nil nav, id
      assert_equal groups, nav.scan(%r{<a href="#([^"]+)">([^<]+)</a>}), id
      groups.each { |(gid, _)| assert_match(/<(?:div|section) id="#{gid}" class="group /, page, "#{id} ##{gid}") }
      # The voting record comes first, ahead of contact details and the map.
      at = groups.map { |(gid, _)| page.index(%(id="#{gid}" class="group )) }
      assert_equal at.sort, at, "#{id} group order"
    end
  end
end
