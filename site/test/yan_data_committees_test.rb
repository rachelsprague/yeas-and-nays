# Tests for _plugins/yan_data.rb: committees. Run all with `make sitetest`.

require_relative "yan_data_helper"

# /committees/, a page per committee from committees.json, and the Committees
# section of member profiles from member files' `committees`.
class CommitteesTest < Minitest::Test
  include SiteBuild

  MEMBER = EscapingTest::MEMBER
  # A senator with no roll calls, so no member page to link to.
  SENATOR = {
    "bioguide_id" => "Y000001", "first_name" => "Sam", "last_name" => "Young", "party" => "D", "caucus_party" => "D",
    "chamber" => "senate", "state" => "AL", "district" => nil, "is_current" => true, "is_voting_member" => true
  }.freeze

  def assignment(id, side, rank, title = nil) = { "bioguide_id" => id, "side" => side, "rank" => rank, "title" => title }

  COMMITTEE = {
    "committee_id" => "HSZZ", "chamber" => "house", "name" => %q(House Committee on "Zz" <zz> O'Zed & Co),
    "url" => "https://zz.house.gov", "minority_url" => "javascript:alert(1)",
    "jurisdiction" => %q(Jurisdiction over "Zz" <zz> O'Zed & Co matters.), "jurisdiction_source" => "https://zz.house.gov/about",
    "member_count" => 3,
    "members" => [
      # Out of rank order, and one ID members.json doesn't have.
      { "bioguide_id" => "X999999", "side" => "minority", "rank" => 2, "title" => nil },
      { "bioguide_id" => "Y000001", "side" => "minority", "rank" => 1, "title" => "Ranking Member" },
      { "bioguide_id" => "Z000001", "side" => "majority", "rank" => 1, "title" => %q(Chair "Zz" <zz> O'Zed & Co) }
    ],
    "subcommittees" => [
      { "committee_id" => "HSZZ01", "name" => %q(Subcommittee "Zz" <zz> O'Zed & Co), "member_count" => 1,
        "members" => [{ "bioguide_id" => "Z000001", "side" => "majority", "rank" => 1, "title" => "Vice Chair" }] }
    ]
  }.freeze

  JOINT = {
    "committee_id" => "JSZZ", "chamber" => "joint", "name" => "Joint Committee on Zz", "url" => nil, "minority_url" => nil,
    "jurisdiction" => nil, "jurisdiction_source" => nil, "member_count" => 2, "subcommittees" => [],
    "members" => [{ "bioguide_id" => "Y000001", "side" => "majority", "rank" => 1, "title" => "Chairman" },
                  { "bioguide_id" => "Z000001", "side" => "minority", "rank" => 1, "title" => nil }]
  }.freeze

  MEMBER_COMMITTEES = [
    { "committee_id" => "HSZZ", "name" => COMMITTEE["name"], "chamber" => "house", "parent_committee_id" => nil,
      "parent_name" => nil, "side" => "majority", "rank" => 1, "title" => "Chair" },
    { "committee_id" => "HSZZ01", "name" => "Subcommittee on Zz", "chamber" => "house", "parent_committee_id" => "HSZZ",
      "parent_name" => COMMITTEE["name"], "side" => "majority", "rank" => 1, "title" => "Vice Chair" },
    # Not on its committee's page (out of step, or a bad ID), so not linked.
    { "committee_id" => %q(HSZZ09"><x), "name" => "Subcommittee on Ww", "chamber" => "house", "parent_committee_id" => "HSZZ",
      "parent_name" => COMMITTEE["name"], "side" => "majority", "rank" => 2, "title" => nil },
    # A subcommittee without its committee, on a committee with no page here.
    { "committee_id" => "HSYY02", "name" => "Subcommittee on Yy", "chamber" => "house", "parent_committee_id" => "HSYY",
      "parent_name" => "House Committee on Yy", "side" => "minority", "rank" => 3, "title" => nil }
  ].freeze

  def build(committees: [COMMITTEE, JOINT], member_committees: MEMBER_COMMITTEES)
    build_site([MEMBER, SENATOR], [[EscapingTest::VOTE, EscapingTest::DOC]], committees: committees,
               member_files: { "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "committees" => member_committees } })
  end

  def test_committee_ids_are_checked_before_they_make_a_path
    assert_equal "/committees/HSAG/", Yan.committee_url("HSAG")
    ["hsag", "HSAG15", "HSAG/..", "XSAG", "", nil].each do |id|
      assert_raises(ArgumentError, id.inspect) { Yan.committee_url(id) }
    end
    assert_equal "HSAG15", Yan.subcommittee_anchor("HSAG15", "HSAG")
    ["HSBA15", "HSAG1", "HSAG15x", nil].each do |id|
      assert_raises(ArgumentError, id.inspect) { Yan.subcommittee_anchor(id, "HSAG") }
    end
  end

  def test_committees_view_splits_sides_by_rank_and_checks_links
    by_id = { "Z000001" => { "last_name" => "Doe" }, "Y000001" => { "last_name" => "Young" } }
    c = Yan.committees_view([COMMITTEE], by_id).first
    assert_equal "/committees/HSZZ/", c["url"]
    assert_equal "House", c["chamber_name"]
    assert_equal "https://zz.house.gov", c["official_url"]
    assert_nil c["minority_url"]
    assert_equal [by_id["Z000001"]], c["sides"]["majority"].map { |r| r["member"] }
    assert_equal [by_id["Y000001"]], c["sides"]["minority"].map { |r| r["member"] }
    assert_equal "Ranking Member", c["sides"]["minority"].first["title"]
    assert_equal [{ "committee_id" => "HSZZ01", "url" => "/committees/HSZZ/#HSZZ01" }],
                 c["subcommittees"].map { |s| s.slice("committee_id", "url") }
    refute c.key?("members")
    assert_equal [], Yan.committees_view(nil, by_id)
  end

  def test_member_committees_groups_subcommittees_under_their_committee
    pages = Yan.committees_view([COMMITTEE], {}).to_h { |c| [c["committee_id"], c] }
    groups = Yan.member_committees(MEMBER_COMMITTEES, pages)
    assert_equal [COMMITTEE["name"], "House Committee on Yy"], groups.map { |g| g["name"] }
    assert_equal ["/committees/HSZZ/", nil], groups.map { |g| g["url"] }
    assert_equal ["Chair", nil], groups.map { |g| g["title"] }
    assert_equal [[{ "name" => "Subcommittee on Zz", "title" => "Vice Chair", "url" => "/committees/HSZZ/#HSZZ01" },
                   { "name" => "Subcommittee on Ww", "title" => nil, "url" => nil }],
                  [{ "name" => "Subcommittee on Yy", "title" => nil, "url" => nil }]], groups.map { |g| g["subcommittees"] }
    assert_equal [], Yan.member_committees(nil, pages)
  end

  def test_committee_sides_order_is_rank_then_name_then_id_and_drops_unknown_sides
    by_id = %w[A1 A2 B1 C1].to_h { |id| [id, { "bioguide_id" => id, "last_name" => id[0] }] }
    list = [assignment("C1", "majority", nil), assignment("A2", "majority", 2), assignment("A1", "majority", 2),
            assignment("B1", "majority", 1), assignment("C1", "other", 1)]
    sides = Yan.committee_sides(list, by_id)
    assert_equal %w[B1 A1 A2 C1], sides["majority"].map { |r| r["member"]["bioguide_id"] }
    assert_equal [], sides["minority"]
    assert_equal %w[majority minority], sides.keys
    assert_raises(KeyError) { Yan.committees_view([COMMITTEE.merge("chamber" => "other")], by_id) }
  end

  # Committee pages are data pages: their own "Show" type, without the explainers' search weight.
  def test_committee_pages_search_as_committees_without_extra_weight
    built = build
    ["/committees/HSZZ/index.html", "/committees/index.html"].each do |path|
      assert_includes built.fetch(path), %(<span hidden data-pagefind-filter="Show:Committees"></span>), path
      refute_includes built.fetch(path), 'data-pagefind-weight="4"', path
      assert_includes built.fetch(path), '<a href="/members/" aria-current="page">Members</a>', path
    end
  end

  def test_committee_pages_list_members_by_side_and_escape_text
    built = build
    page = without_footer(built.fetch("/committees/HSZZ/index.html"))
    assert_includes page, %(<h1 class="vote-h">House Committee on &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</h1>)
    assert_includes page, %(<p class="soft">Jurisdiction over &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co matters.</p>)
    assert_includes page, %(<a class="link" href="https://zz.house.gov">Committee website</a>)
    assert_includes page, %(<a class="link" href="https://zz.house.gov/about">Jurisdiction source</a>)
    refute_includes page, "javascript:"
    assert_includes page, "2 members"
    majority = page[/id="members-majority".*?<\/ul>/m]
    assert_includes majority, %(<a class="headline-link" href="/members/Z000001/">)
    assert_includes majority, "Chair &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"
    # No roll calls, so no page: the row is text.
    minority = page[/id="members-minority".*?<\/ul>/m]
    assert_includes minority, %(<span class="row">)
    refute_includes minority, "/members/Y000001/"
    assert_includes minority, "Ranking Member"
    assert_includes page, %(<details class="crs" id="HSZZ01">)
    assert_includes page, "Subcommittee &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"
    assert_includes page, %(id="HSZZ01-majority")
    ["O'Zed", "& Co", "<zz>", %("Zz")].each { |raw| refute_includes page, raw }

    # Joint committees name each member's chamber.
    joint = built.fetch("/committees/JSZZ/index.html")
    assert_includes joint, %(<span class="kicker muted">U.S. Senate · Chairman</span>)
    assert_includes joint, %(<span class="kicker muted">U.S. House</span>)
    refute_includes joint, "Subcommittees"
    assert_includes joint, %(<meta name="description" content="Members of the Joint Committee on Zz, as published by congress-legislators.">)
    assert_includes page, %(content="Members and subcommittees of the House Committee on &quot;Zz&quot;)

    index = without_footer(built.fetch("/committees/index.html"))
    assert_includes index, %(<a class="link" href="/committees/HSZZ/">House Committee on &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</a>)
    assert_includes index, "· 2 members · 1 subcommittee</span>"
    # The subcommittee is listed under its committee, linking to its section.
    assert_includes index, %(<a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</a>)
    refute_includes index, "<zz>"
    assert_includes index, %(<h2 id="joint-h" class="section-h">Joint committees</h2>)
    refute_includes index, %(id="senate-h")
    assert_includes built.fetch("/index.html")[%r{<footer.*</footer>}m], %(<a href="/committees/">Committees</a>)
    assert_includes built.fetch("/members/index.html"), %(<a href="/committees/">committees and their members</a>)
  end

  def test_member_profile_lists_committees_with_titles_and_subcommittees
    section = build.fetch("/members/Z000001/index.html")[%r{<section aria-labelledby="committees-h".*?</section>}m]
    assert_includes section, %(<a class="link" href="/committees/HSZZ/">House Committee on &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</a> · Chair)
    assert_includes section, %(<li class="small"><a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee on Zz</a> · Vice Chair</li>)
    assert_includes section, %(<li class="small">Subcommittee on Ww</li>)
    refute_includes section, "HSZZ09"
    # No page for that committee here, so names without links.
    assert_includes section, "House Committee on Yy\n"
    assert_includes section, %(<li class="small">Subcommittee on Yy</li>)
  end

  def test_no_section_or_pages_without_assignments_or_the_file
    built = build_site([MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    assert_includes built.fetch("/committees/index.html"), "Committee lists aren't available yet."
    assert_equal ["/committees/index.html"], built.keys.grep(%r{\A/committees/})
    refute_includes built.fetch("/members/Z000001/index.html"), "committees-h"
    refute_includes build(member_committees: []).fetch("/members/Z000001/index.html"), "committees-h"
  end
end

class ClosedMeetingsTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 1, 12, 0, 0, "-05:00")
  ODD = %q("Zz" <zz> O'Zed & Co)

  def meeting(id, chamber, time, committees: [], status: "scheduled", **rest)
    { "meeting_id" => id, "chamber" => chamber, "congress" => 119, "meeting_time_et" => time,
      "meeting_date" => time[0, 10], "meeting_type" => chamber == "senate" ? "Closed Hearing" : "Hearing",
      "meeting_status" => status, "title" => "Closed briefing", "building" => nil, "room" => nil,
      "closed_basis" => chamber == "senate" ? "type" : "title", "url" => "https://www.congress.gov/event/x",
      "committees" => committees }.merge(rest.transform_keys(&:to_s))
  end

  # Earliest first, as the export lists them.
  MEETINGS = [
    { id: "s-1", chamber: "senate", time: "2026-11-23T10:00:00" }, # more than a week back: left out
    { id: "s-2", chamber: "senate", time: "2026-11-25T10:00:00" },
    { id: "h-3", chamber: "house", time: "2026-11-30T14:00:00" },
    { id: "s-4", chamber: "senate", time: "2026-12-01T14:15:00" },
    { id: "h-5", chamber: "house", time: "2026-12-01T09:30:00" },
    { id: "s-6", chamber: "senate", time: "2026-12-02T12:00:00" }
  ].freeze

  def test_upcoming_recent_and_today_by_chamber
    meetings = MEETINGS.map { |m| meeting(m[:id], m[:chamber], m[:time]) }
    view = Yan.closed_meetings(meetings, {}, NOW)
    assert_equal %w[s-4 h-5 s-6], view["upcoming"].map { |l| l["meeting_id"] }
    assert_equal %w[h-3 s-2], view["recent"].map { |l| l["meeting_id"] }
    assert_equal({ "house" => %w[h-5], "senate" => %w[s-4] }, view["today"].transform_values { |l| l.map { |x| x["meeting_id"] } })
    s4 = view["upcoming"].first
    assert_equal ["2026-12-01", "2:15 p.m. ET", "Tuesday, Dec. 1, 2026", "Senate", nil],
                 s4.values_at("date", "time", "day", "chamber_name", "status")
    assert_equal({ "upcoming" => [], "recent" => [], "today" => { "house" => [], "senate" => [] } },
                 Yan.closed_meetings(nil, {}, NOW))
  end

  def test_status_place_url_and_committee_links
    committees = { "SSFR" => { "url" => "/committees/SSFR/",
                               "subcommittees" => [{ "committee_id" => "SSFR09", "url" => "/committees/SSFR/#SSFR09" }] } }
    m = meeting("s-1", "senate", "2026-12-01T14:15:00", status: "postponed", building: "Capitol Visitor Center (Senate side)",
                room: "217", url: "javascript:alert(1)",
                committees: [{ "committee_id" => "SSFR", "name" => "Foreign Relations" },
                             { "committee_id" => "SSFR09", "name" => "A subcommittee" },
                             { "committee_id" => "SSFR77", "name" => "A subcommittee not listed" },
                             { "committee_id" => nil, "name" => "Not in congress-legislators" }])
    line = Yan.closed_meetings([m], committees, NOW)["upcoming"].first
    assert_equal "Postponed", line["status"]
    assert_equal "Capitol Visitor Center (Senate side), 217", line["place"]
    assert_nil line["url"]
    assert_equal ["/committees/SSFR/", "/committees/SSFR/#SSFR09", nil, nil], line["committees"].map { |c| c["url"] }
    assert_nil Yan.closed_meetings([meeting("s-2", "senate", "2026-12-01T10:00:00", room: "")], {}, NOW)["upcoming"].first["place"]
  end

  def test_schedule_and_board_show_them_with_text_escaped
    odd = meeting("s-4", "senate", "2026-12-01T14:15:00", title: "Briefing on #{ODD}", building: ODD, room: "217",
                  meeting_type: "Closed #{ODD}", committees: [{ "committee_id" => nil, "name" => "Committee on #{ODD}" }])
    meetings = [meeting("s-2", "senate", "2026-11-25T10:00:00"), odd,
                meeting("h-5", "house", "2026-12-01T09:30:00", status: "postponed",
                        committees: [{ "committee_id" => nil, "name" => "House Committee on Zz" }])]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", closed_meetings: meetings)
    esc = "&quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"

    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="closed".*?</section>}m]
    assert_includes schedule, "Coming up"
    assert_includes schedule, "Earlier"
    assert_includes schedule, "Senate · Tuesday, Dec. 1, 2026, 2:15 p.m. ET · Closed #{esc}"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/x">Briefing on #{esc}</a>)
    assert_includes schedule, "Committee on #{esc}"
    assert_includes schedule, "#{esc}, 217"
    assert_includes schedule, "House · Tuesday, Dec. 1, 2026, 9:30 a.m. ET · Hearing · Postponed"
    refute_includes schedule, ODD

    refute_match(/closed committee meetings/i, built.fetch("/index.html"))

    today = built.fetch("/board/index.html")[%r{<section class="board-screen" data-screen="today".*?</section>}m]
    assert_includes today, "Closed committee meetings: 1"
    # Nothing more to list: the "And N more." line is there, hidden and
    # empty, for board.js to fill in if it drops items to fit the screen.
    assert_includes today, '<p class="small muted nums" data-trim-more hidden></p>'
    refute_includes today, "more.</p>"
    assert_includes today, "2:15 p.m. ET · Closed #{esc}"
    refute_includes today, "Briefing on"
    refute_includes today, ODD
  end

  # Blank values count as missing; a committee without a name is dropped;
  # canceled meetings are left out of the day's lists.
  def test_blank_values_no_committees_and_canceled_meetings
    blank = meeting("s-1", "senate", "2026-12-01T10:00:00", status: nil, meeting_type: " ", title: "",
                    committees: [{ "committee_id" => "SSFR", "name" => " " }])
    line = Yan.closed_meetings([blank], {}, NOW)["upcoming"].first
    assert_equal [nil, nil, nil, []], line.values_at("status", "type", "title", "committees")
    untitled = meeting("s-2", "senate", "2026-12-01T11:00:00", status: "", title: "A closed briefing")
    assert_equal ["A closed briefing", nil], Yan.closed_meetings([untitled], {}, NOW)["upcoming"].first.values_at("title", "status")
    canceled = meeting("s-3", "senate", "2026-12-01T12:00:00", status: "canceled")
    view = Yan.closed_meetings([untitled, canceled], {}, NOW)
    assert_equal %w[s-2 s-3], view["upcoming"].map { |l| l["meeting_id"] }
    assert_equal %w[s-2], view["today"]["senate"].map { |l| l["meeting_id"] }
    assert_equal [], view["today"]["house"]
    # A committee page without a subcommittees list doesn't stop the build.
    sub = { "committee_id" => "SSFR09", "name" => "A subcommittee" }
    assert_nil Yan.closed_meeting_committee(sub, { "SSFR" => { "url" => "/committees/SSFR/" } })["url"]
  end

  def test_pages_with_blank_fields_more_than_three_meetings_and_one_chamber
    committee = ->(n) { [{ "committee_id" => nil, "name" => "Committee #{n}" }] }
    meetings = [meeting("s-1", "senate", "2026-12-01T09:00:00", status: nil, meeting_type: "", title: "Untitled briefing"),
                *(2..5).map { |n| meeting("s-#{n}", "senate", "2026-12-01T1#{n}:00:00", committees: committee.(n)) },
                meeting("s-6", "senate", "2026-12-01T16:00:00", status: "canceled", committees: committee.(6))]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 08:00:00 -0500", closed_meetings: meetings)

    # Closed meetings alone, with no hearings, still give the page its Committees tab.
    page = built.fetch("/schedule/index.html")
    assert_equal %w[floor committees], page.scan(/data-panel-tab="(\w+)"/).flatten
    assert_match %r{<div id="committees" data-panel>\s*<section class="section" id="closed"}, page
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="closed".*?</section>}m]
    first = schedule[%r{<li class="closed-item".*?</li>}m]
    assert_includes first, "Senate · Tuesday, Dec. 1, 2026, 9 a.m. ET</span>"
    assert_includes first, %(<span class="t"><a class="link" href="https://www.congress.gov/event/x">Untitled briefing</a></span>)
    assert_equal 1, first.scan("Untitled briefing").size
    assert_includes schedule, "Committee 6"
    assert_includes schedule, "Canceled"

    today = built.fetch("/board/index.html")[%r{<section class="board-screen" data-screen="today".*?</section>}m]
    assert_includes today, "Closed committee meetings: 5"
    assert_includes today, "And 2 more."
    assert_equal 1, today.scan("Closed committee meetings:").size
  end

  def test_no_section_or_lines_without_the_file
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes built.fetch("/schedule/index.html"), "closed-h"
    # Nothing but the floor: no tab row.
    refute_includes built.fetch("/schedule/index.html"), "data-panel-tab"
    refute_includes built.fetch("/board/index.html"), "Closed committee meetings:"
  end
end

class HearingsTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 1, 12, 0, 0, "-05:00")
  ODD = %q("Zz" <zz> O'Zed & Co)
  ESC = "&quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"

  def hearing(id, chamber, time, committees: [], witnesses: [], **rest)
    { "meeting_id" => id, "chamber" => chamber, "congress" => 119, "meeting_time_et" => time,
      "meeting_date" => time[0, 10], "meeting_type" => chamber == "senate" ? "Open Hearing" : "Hearing",
      "meeting_status" => "scheduled", "title" => "Hearing #{id}", "building" => nil, "room" => nil,
      "url" => "https://www.congress.gov/event/#{id}", "committees" => committees,
      "witnesses" => witnesses }.merge(rest.transform_keys(&:to_s))
  end

  def zz(sub = nil) = [{ "committee_id" => "HSZZ#{sub}", "name" => sub ? "Subcommittee on Zz" : "Zz" }]

  def test_this_week_by_day_and_each_committees_upcoming_and_earlier
    hearings = [
      hearing("h-1", "house", "2026-11-20T10:00:00", committees: zz),
      hearing("h-2", "house", "2026-11-30T10:00:00", committees: zz("01")),
      hearing("s-3", "senate", "2026-12-01T09:00:00"),
      hearing("h-4", "house", "2026-12-01T10:00:00", committees: zz + [{ "committee_id" => "HSZZ01", "name" => "Sub" }]),
      hearing("h-5", "house", "2026-12-07T10:00:00", committees: zz, meeting_status: "canceled"),
      hearing("h-6", "house", "2026-12-08T10:00:00", committees: zz) # past the week
    ]
    view = Yan.hearings(hearings, {}, NOW)
    assert_equal [["Tuesday, Dec. 1, 2026", %w[s-3 h-4]], ["Monday, Dec. 7, 2026", %w[h-5]]],
                 view["week"].map { |d| [d["day"], d["hearings"].map { |h| h["meeting_id"] }] }
    assert_equal "Canceled", view["week"].last["hearings"].first["status"]
    zz_view = view["by_committee"]["HSZZ"]
    assert_equal %w[h-4 h-5 h-6], zz_view["upcoming"].map { |h| h["meeting_id"] }
    # Latest first; a subcommittee's hearing counts for its committee, once.
    assert_equal %w[h-2 h-1], zz_view["earlier"].map { |h| h["meeting_id"] }
    assert_equal 2, zz_view["earlier_total"]
    assert_equal ["HSZZ"], view["by_committee"].keys
    assert_equal({ "week" => [], "by_committee" => {} }, Yan.hearings(nil, {}, NOW))
  end

  def test_a_joint_hearing_listed_once_per_committee_is_one_line
    w = [{ "name" => "Mr. A", "organization" => "Org", "position" => nil }]
    a = hearing("h-1", "house", "2026-12-02T13:00:00", room: "2154", title: "Joint", witnesses: w,
                committees: [{ "committee_id" => "HSGO05", "name" => "Sub 5" }])
    b = hearing("h-2", "house", "2026-12-02T13:00:00", room: "2154", title: "Joint", witnesses: w,
                committees: [{ "committee_id" => "HSGO12", "name" => "Sub 12" }],
                video_url: "https://www.youtube.com/watch?v=b")
    other_room = hearing("h-3", "house", "2026-12-02T13:00:00", room: "2128", title: "Joint")
    canceled = hearing("h-4", "house", "2026-12-02T13:00:00", room: "2154", title: "Joint", meeting_status: "canceled")
    untitled = [5, 6].map { |n| hearing("h-#{n}", "house", "2026-12-02T13:00:00", room: nil, title: nil) }
    day = Yan.hearings([a, b, other_room, canceled, *untitled], {}, NOW)["week"].first["hearings"]
    assert_equal %w[h-1 h-3 h-4 h-5 h-6], day.map { |h| h["meeting_id"] }
    assert_equal ["Sub 5", "Sub 12"], day.first["committees"].map { |c| c["name"] }
    assert_equal ["Mr. A"], day.first["witnesses"].map { |x| x["name"] }
    assert_equal ["HSGO"], day.first["committee_ids"]
    # Either listing's video serves the merged line.
    assert_equal "https://www.youtube.com/watch?v=b", day.first["video_url"]
    assert_nil day[1]["video_url"]
  end

  def open_meeting(id, chamber, time, type, **rest)
    hearing(id, chamber, time, meeting_type: type, title: "Meeting #{id}", **rest).except("witnesses")
  end

  def test_open_meetings_are_listed_with_hearings_in_time_order_and_labeled_by_type
    hearings = [hearing("h-1", "house", "2026-12-01T10:00:00", committees: zz),
                hearing("s-2", "senate", "2026-12-01T14:00:00")]
    meetings = [open_meeting("h-3", "house", "2026-12-01T10:00:00", "Markup", committees: zz("01")),
                open_meeting("s-4", "senate", "2026-12-01T09:30:00", " Open Business Meeting "),
                open_meeting("h-5", "house", "2026-12-02T10:00:00", "Meeting"),
                open_meeting("h-6", "house", "2026-12-02T11:00:00", nil),
                open_meeting("h-7", "house", "2026-11-20T10:00:00", "Markup", committees: zz)]
    view = Yan.hearings(hearings, {}, NOW, meetings)
    lines = view["week"].flat_map { |d| d["hearings"] }
    # A hearing comes first at the same start.
    assert_equal %w[s-4 h-1 h-3 s-2 h-5 h-6], lines.map { |l| l["meeting_id"] }
    assert_equal ["Business meeting", "Hearing", "Markup", "Hearing", "Meeting", nil], lines.map { |l| l["kind"] }
    assert_equal [false, true, false, true, false, false], lines.map { |l| l["hearing"] }
    assert_equal "Business meeting", Yan.meeting_kind("OPEN BUSINESS MEETING")
    assert_equal [], lines.first["witnesses"]
    zz_view = view["by_committee"]["HSZZ"]
    assert_equal %w[h-1 h-3], zz_view["upcoming"].map { |l| l["meeting_id"] }
    assert_equal %w[h-7], zz_view["earlier"].map { |l| l["meeting_id"] }
    # With no hearings file, the meetings still show.
    assert_equal %w[s-4 h-3], Yan.hearings(nil, {}, NOW, meetings)["week"].first["hearings"].map { |l| l["meeting_id"] }
  end

  def test_a_hearing_and_a_meeting_alike_are_never_merged
    a = hearing("h-1", "house", "2026-12-01T10:00:00", room: "2154", title: "Same")
    b = open_meeting("h-2", "house", "2026-12-01T10:00:00", "Markup", room: "2154", title: "Same")
    lines = Yan.hearings([a], {}, NOW, [b])["week"].first["hearings"]
    assert_equal %w[h-1 h-2], lines.map { |l| l["meeting_id"] }
  end

  def test_board_lists_hearings_only
    meetings = [open_meeting("h-2", "house", "2026-12-01T09:00:00", "Markup")]
    board = Yan.board_hearings(Yan.hearings([hearing("h-1", "house", "2026-12-01T10:00:00")], {}, NOW, meetings)["week"])
    assert_equal %w[h-1], board["chambers"].first["days"].flat_map { |d| d["hearings"] }.map { |l| l["meeting_id"] }
    assert_equal 0, board["chambers"].first["more"]
    assert_nil Yan.board_hearings(Yan.hearings(nil, {}, NOW, meetings)["week"])
  end

  def test_schedule_and_committee_page_show_open_meetings_labeled_with_text_escaped
    odd = open_meeting("h-1", "house", "2026-12-01T10:00:00", "Markup", title: "Markup of #{ODD}",
                       committees: [{ "committee_id" => "HSZZ01", "name" => "Subcommittee on #{ODD}" }])
    senate = open_meeting("s-2", "senate", "2026-12-02T09:30:00", "Open Business Meeting", title: nil)
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE],
                       open_meetings: [odd, senate])
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, "Committee hearings and markups this week"
    assert_includes schedule, "House · Markup · 10 a.m. ET"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/h-1">Markup of #{ESC}</a>)
    # An untitled meeting is named by its type.
    assert_includes schedule, "Senate · Business meeting · 9:30 a.m. ET"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/s-2">Business meeting</a>)
    refute_includes schedule, "<summary>"
    refute_includes schedule, ODD
    # Only hearings go on the board, so there's no board screen or link.
    refute_includes schedule, "screen=hearings"
    refute_includes built.fetch("/board/index.html"), 'data-screen="hearings"'

    page = built.fetch("/committees/HSZZ/index.html")[%r{<section aria-labelledby="hearings-h".*?</section>}m]
    assert_includes page, "Hearings and markups"
    assert_includes page, "House · Markup · Tuesday, Dec. 1, 2026, 10 a.m. ET"
    refute_includes page, ODD
  end

  def test_earlier_hearings_are_capped_per_committee
    many = (1..25).map { |n| hearing("h-#{n}", "house", format("2026-11-%02dT10:00:00", n), committees: zz) }
    zz_view = Yan.hearings(many, {}, NOW)["by_committee"]["HSZZ"]
    assert_equal Yan::COMMITTEE_HEARINGS_EARLIER, zz_view["earlier"].size
    assert_equal "h-25", zz_view["earlier"].first["meeting_id"]
    assert_equal 25, zz_view["earlier_total"]
  end

  def test_witnesses_as_listed_with_blank_values_dropped
    h = hearing("h-1", "house", "2026-12-01T10:00:00", witnesses: [
      { "name" => "Ms. A", "organization" => "Org A", "position" => "Director" },
      { "name" => "Mr. B", "organization" => " ", "position" => nil },
      { "name" => " ", "organization" => "Nobody named" }
    ])
    line = Yan.hearings([h], {}, NOW)["week"].first["hearings"].first
    assert_equal [{ "name" => "Ms. A", "detail" => "Director, Org A" }, { "name" => "Mr. B", "detail" => nil }],
                 line["witnesses"]
  end

  def test_schedule_and_committee_page_show_them_with_text_escaped
    odd = hearing("h-1", "house", "2026-12-01T10:00:00", title: "Hearing on #{ODD}", building: ODD, room: "2128",
                  committees: [{ "committee_id" => "HSZZ01", "name" => "Subcommittee on #{ODD}" }],
                  witnesses: [{ "name" => "Ms. #{ODD}", "organization" => ODD, "position" => "Director" }],
                  video_url: "https://www.youtube.com/watch?v=a&t=\"1\"")
    senate = hearing("s-2", "senate", "2026-12-02T09:30:00", url: "javascript:alert(1)",
                     video_url: "javascript:alert(2)")
    earlier = hearing("h-3", "house", "2026-11-20T10:00:00", committees: zz,
                      video_url: "https://www.senate.gov/isvp/?comm=zz")
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE],
                       hearings: [earlier, odd, senate])

    # Hearings sit in the Committees panel, with a tab for it.
    page = built.fetch("/schedule/index.html")
    assert_includes page, '<button type="button" data-panel-tab="committees" aria-controls="committees" aria-pressed="false">Committees</button>'
    assert_match %r{<div id="committees" data-panel>\s*<section class="section" id="hearings"}, page
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, "Tuesday, Dec. 1, 2026"
    assert_includes schedule, "House · Hearing · 10 a.m. ET"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/h-1">Hearing on #{ESC}</a>)
    assert_includes schedule, %(<a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee on #{ESC}</a>) +
                              %(<span class="muted"> (House Committee on #{ESC})</span>)
    # The video links out beside the place, escaped.
    assert_includes schedule, %(#{ESC}, 2128 · <a class="link" href="https://www.youtube.com/watch?v=a&amp;t=&quot;1&quot;">Video</a>)
    assert_includes schedule, "<summary>1 witness</summary>"
    assert_includes schedule, "Ms. #{ESC}<span class=\"muted\">, Director, #{ESC}</span>"
    # A link that isn't the web's is dropped; the title stays.
    assert_includes schedule, "Senate · Hearing · 9:30 a.m. ET"
    refute_includes schedule, "javascript:"
    refute_includes schedule, "h-3"
    refute_includes schedule, ODD

    page = built.fetch("/committees/HSZZ/index.html")[%r{<section aria-labelledby="hearings-h".*?</section>}m]
    assert_includes page, "Coming up"
    assert_includes page, "House · Hearing · Tuesday, Dec. 1, 2026, 10 a.m. ET"
    assert_includes page, "Earlier"
    assert_includes page, "Hearing h-3"
    # With no place listed, the video has the line to itself.
    assert_includes page, %(<span class="small muted"><a class="link" href="https://www.senate.gov/isvp/?comm=zz">Video</a></span>)
    refute_includes page, "Hearing s-2"
    refute_includes page, ODD
  end

  def test_nothing_shown_without_hearings
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE])
    refute_includes built.fetch("/schedule/index.html"), "hearings-h"
    refute_includes built.fetch("/committees/HSZZ/index.html"), "hearings-h"
    refute_includes built.fetch("/board/index.html"), 'data-screen="hearings"'
    refute_includes built.fetch("/keep-up/index.html"), "screen=hearings"
  end

  # The board screen: per chamber, the first few of the week's hearings by day,
  # canceled ones left out, and a count of the rest; nil with none at all.
  def test_board_hearings_per_chamber_capped_without_canceled
    shown = Yan::BOARD_HEARINGS_SHOWN
    house = (1..shown + 2).map { |n| hearing("h-#{n}", "house", format("2026-12-%02dT10:00:00", n.clamp(1, 3))) }
    canceled = hearing("h-0", "house", "2026-12-01T09:00:00", meeting_status: "canceled")
    postponed = hearing("s-1", "senate", "2026-12-02T09:30:00", meeting_status: "postponed")
    board = Yan.board_hearings(Yan.hearings([canceled, *house, postponed], {}, NOW)["week"])
    house_view, senate_view = board["chambers"]
    assert_equal %w[house senate], board["chambers"].map { |c| c["chamber"] }
    assert_equal [["Tuesday, Dec. 1, 2026", %w[h-1]], ["Wednesday, Dec. 2, 2026", %w[h-2]],
                  ["Thursday, Dec. 3, 2026", house.drop(2).first(shown - 2).map { |h| h["meeting_id"] }]],
                 house_view["days"].map { |d| [d["day"], d["hearings"].map { |h| h["meeting_id"] }] }
    assert_equal 2, house_view["more"]
    assert_equal [["Wednesday, Dec. 2, 2026", %w[s-1]]],
                 senate_view["days"].map { |d| [d["day"], d["hearings"].map { |h| h["meeting_id"] }] }
    assert_equal 0, senate_view["more"]
    assert_nil Yan.board_hearings(Yan.hearings([canceled], {}, NOW)["week"])
    assert_nil Yan.board_hearings([])
  end

  def test_board_shows_them_after_the_floor_screen_with_text_escaped
    odd = hearing("h-1", "house", "2026-12-01T10:00:00", title: "Hearing on #{ODD}", building: ODD, room: "2128",
                  committees: [{ "committee_id" => "HSZZ01", "name" => "Subcommittee on #{ODD}" }],
                  witnesses: [{ "name" => "Ms. #{ODD}", "organization" => ODD, "position" => "Director" }],
                  video_url: "https://www.youtube.com/watch?v=a")
    later = (2..Yan::BOARD_HEARINGS_SHOWN + 1).map { |n| hearing("h-#{n}", "house", "2026-12-03T14:00:00", title: "Hearing #{n}") }
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE],
                       hearings: [odd, *later])
    html = built.fetch("/board/index.html")
    assert_equal %w[today votes floor hearings], html.scan(/data-screen="([^"]+)"/).flatten.first(4)
    screen = html[%r{<section class="board-screen" data-screen="hearings".*?</section>}m]
    assert_includes screen, '<h2 id="b-hearings-h" class="board-h">Committee hearings</h2>'
    house, senate = screen.split('<h3 class="board-sub">Senate</h3>')
    assert_equal ["Tuesday, Dec. 1, 2026", "Thursday, Dec. 3, 2026"],
                 house.scan(%r{<h4 class="kicker muted nums board-day" data-trim-day>([^<]+)</h4>}).flatten
    # The column's count for board.js to recount if it drops hearings to fit
    # the screen: the week's, listed and more. A chamber with none has no count.
    assert_includes house, %(<div class="board-floor" data-trim="#{Yan::BOARD_HEARINGS_SHOWN + 1}">)
    assert_includes house, '<p class="small muted nums" data-trim-more="this week">And 1 more this week.</p>'
    refute_includes senate, "data-trim"
    assert_includes house, %(<a class="link" href="https://www.congress.gov/event/h-1">Hearing on #{ESC}</a>)
    assert_includes house, %(<a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee on #{ESC}</a>)
    # Each column is headed by its chamber, so a line's kicker is its time.
    assert_includes house, '<span class="kicker muted nums">10 a.m. ET</span>'
    assert_equal Yan::BOARD_HEARINGS_SHOWN, house.scan('class="hearing-item"').size
    assert_includes house, "And 1 more this week."
    # No room, video link or witnesses on the wall display.
    refute_includes screen, "2128"
    refute_includes screen, "youtube"
    refute_includes screen, "witness"
    refute_includes screen, ODD
    assert_includes senate, "No open hearings listed this week."
    # /keep-up/ shows the screen's card, after the floor screen's, with its picture.
    keep = built.fetch("/keep-up/index.html")
    assert_equal %w[today votes floor hearings], keep.scan(%r{<dt><a href="/board/\?screen=(\w+)">}).flatten.first(4)
    assert_includes keep, 'src="/assets/img/board/hearings.webp"'
    assert File.exist?(File.join(SiteBuild::SOURCE, "assets/img/board/hearings.webp"))
    # The schedule's hearings section links the screen.
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, '<a class="link" href="/board/?screen=hearings">status board</a>'
  end

  # Every hearing this week canceled: /schedule/ lists them, but there's no board screen to link.
  def test_no_board_link_when_every_hearing_is_canceled
    canceled = hearing("h-1", "house", "2026-12-01T10:00:00", meeting_status: "canceled")
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", hearings: [canceled])
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, "Canceled"
    refute_includes schedule, "screen=hearings"
    refute_includes built.fetch("/board/index.html"), 'data-screen="hearings"'
  end
end
