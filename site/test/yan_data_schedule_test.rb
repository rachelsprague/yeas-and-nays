# Tests for _plugins/yan_data.rb: schedule. Run all with `make sitetest`.

require_relative "yan_data_helper"

class ScheduleTest < Minitest::Test
  def test_category_drops_the_house_lead_in
    assert_equal "Under suspension of the rules",
                 Yan.schedule_category("Items that may be considered under suspension of the rules")
    assert_equal "Pursuant to a rule", Yan.schedule_category("Items that may be considered pursuant to a rule")
    assert_nil Yan.schedule_category("Items that may be considered")
    assert_nil Yan.schedule_category(nil)
  end

  def test_convene_label
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET", Yan.convene_label("2026-11-16T15:00:00")
    assert_equal "Thursday, Nov. 12, 2026, at noon ET", Yan.convene_label("2026-11-12T12:00:00")
    assert_equal "Tuesday, Nov. 17, 2026, at 10:30 a.m. ET", Yan.convene_label("2026-11-17T10:30:00")
  end

  def item(chamber, id, week: nil, vote_id: nil)
    { "chamber" => chamber, "item_id" => id, "week_date" => week, "vote_id" => vote_id,
      "category" => "Items that may be considered under suspension of the rules" }
  end

  def test_coming_up_skips_voted_items_and_earlier_house_weeks
    votes = { "h1" => { "url" => "/votes/119/house/2/1/", "result_label" => "Passed" } }
    view = Yan.schedule_view({ "items" => [
      item("house", "a", week: "2026-11-09"),
      item("house", "b", week: "2026-11-16", vote_id: "h1"),
      item("house", "c", week: "2026-11-16"),
      item("senate", "d"),
      item("senate", "e", vote_id: "s9")
    ], "senate_next_convene_et" => "2026-11-16T15:00:00" }, votes, Date.new(2026, 11, 13))

    assert_equal ["c"], view["upcoming_house"].map { |i| i["item_id"] }
    assert_equal "2026-11-16", view["upcoming_week"]
    assert_equal ["d"], view["upcoming_senate"].map { |i| i["item_id"] }
    assert_equal ["2026-11-09", "2026-11-16"], view["house_weeks"].map { |w| w["week_date"] }
    voted = view["house_weeks"].last["groups"].first["items"].first
    assert_equal ["/votes/119/house/2/1/", "Passed"], [voted["vote_url"], voted["result_label"]]
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET", view["senate_next_convene"]
  end

  def test_senate_items_without_a_house_schedule
    view = Yan.schedule_view({ "items" => [item("senate", "d")] }, {}, Date.new(2026, 11, 13))
    assert_equal [["d"], [], nil, []],
                 [view["upcoming_senate"].map { |i| i["item_id"] }, view["upcoming_house"], view["upcoming_week"],
                  view["house_weeks"]]
  end

  def test_empty_schedule
    view = Yan.schedule_view({ "items" => [] }, {}, Date.new(2026, 11, 13))
    assert_equal [[], [], nil, nil], view.values_at("upcoming_house", "upcoming_senate", "upcoming_week",
                                                   "senate_next_convene")
  end

  def test_a_convene_time_already_past_is_left_out_of_the_text
    schedule = { "items" => [], "senate_next_convene_et" => "2026-11-16T15:00:00" }
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET",
                 Yan.schedule_view(schedule, {}, Time.new(2026, 11, 16, 14, 59))["senate_next_convene"]
    assert_nil Yan.schedule_view(schedule, {}, Time.new(2026, 11, 16, 15, 1))["senate_next_convene"]
  end
end

# Builds /schedule/ on Friday, Nov. 13, 2026, from a small floor schedule export.
class SchedulePageTest < Minitest::Test
  include SiteBuild
  include HouseItem

  MEMBER = {
    "bioguide_id" => "Z000001", "official_full_name" => "Jane Doe", "first_name" => "Jane", "last_name" => "Doe",
    "party" => "R", "caucus_party" => "R", "chamber" => "house", "state" => "AL", "district" => 4,
    "is_current" => true, "is_voting_member" => true
  }.freeze

  VOTE = {
    "vote_id" => "h119-2-0316", "congress" => 119, "chamber" => "house", "session" => 2, "roll_number" => 316,
    "vote_date" => "2026-11-10", "question" => "On Passage", "result" => "Passed", "bill_type" => "hr",
    "bill_number" => "5549", "measure_number" => "H R 5549", "measure_title" => "Voted Act"
  }.freeze

  DOC = { "positions" => { "Z000001" => "Yea" }, "party_totals" => { "R" => { "yes" => 1 } },
          "caucus_majority_position" => {}, "against_party_majority" => [], "summary" => nil }.freeze

  def senate(id, label, title, amends: nil)
    { "chamber" => "senate", "item_id" => id, "filed_date" => "2026-11-12", "question" => "On the Cloture Motion",
      "measure_number" => nil, "bill_type" => nil, "measure_label" => label, "title" => title,
      "amends" => amends, "congress_gov_url" => nil, "vote_id" => nil }
  end

  def page
    @page ||= build_site([MEMBER], [[VOTE, DOC]], files: "schedule/index.html", time: "2026-11-13 12:00:00 -0500",
                         schedule: { "items" => [
                           house("a", "H.R. 3978", "Linked Act", bill_type: "hr",
                                 url: "https://www.congress.gov/bill/119th-congress/house-bill/3978"),
                           house("b", "H.R. 5549", "Voted Act", bill_type: "hr", vote_id: "h119-2-0316"),
                           house("c", "H. Res. ___", "Unnumbered resolution"),
                           house("f", nil, "House item with no label"),
                           senate("d", "PN1272-3", "A nomination"),
                           senate("e", "Amendment to H.R. 2347", "An amendment", amends: "H.R. 2347"),
                           senate("g", nil, "Senate item with no label")
                         ], "senate_next_convene_et" => "2026-11-16T15:00:00" })["/schedule/index.html"]
  end

  def week(date) = page[/<section class="cal-week" data-row data-week="#{date}".*?<\/section>/m]

  def test_the_convene_time_shows_until_it_has_passed
    assert_includes page, "The Senate is scheduled to convene Monday, Nov. 16, 2026, at 3 p.m. ET."
    assert_includes week("2026-11-16"), "3 p.m. ET"
    after = build_site([MEMBER], [[VOTE, DOC]], files: "schedule/index.html", time: "2026-11-16 15:30:00 -0500",
                       schedule: { "items" => [], "senate_next_convene_et" => "2026-11-16T15:00:00" })
    refute_includes after["/schedule/index.html"], "scheduled to convene"
    refute_includes after["/schedule/index.html"], "3 p.m. ET"
  end

  def test_house_items_are_pending_in_their_week_and_the_voted_one_is_on_its_day
    this_week = week("2026-11-09")
    pending = this_week[/House: on this week.*/m]
    assert_includes pending, %(href="https://www.congress.gov/bill/119th-congress/house-bill/3978")
    assert_includes pending, "Items that may be considered under suspension of the rules"
    refute_includes pending, "Voted Act"
    # The roll call is in Tuesday's cell, the day it was taken.
    tuesday = this_week[/<span class="kicker soft">Tue<\/span>.*?<span class="kicker soft">Wed<\/span>/m]
    assert_includes tuesday, %(<a class="headline-link" href="/votes/119/house/2/316/">)
  end

  def test_house_items_decided_without_a_roll_call_show_the_clerks_wording
    items = [house("a", "H.R. 1", "Pending Act"),
             house("b", "H.R. 2", "Decided Act").merge(
               "decided_date" => "2026-11-10", "decided_question" => "On motion to suspend the rules & pass the bill",
               "decided_outcome" => "Agreed to by voice vote"
             )]
    html = build_site([MEMBER], [[VOTE, DOC]], files: "schedule/index.html", time: "2026-11-13 12:00:00 -0500",
                      schedule: { "items" => items })["/schedule/index.html"]
    pending, decided = html.split("decided without a roll call</h4>", 2)
    assert_includes pending, "no decision recorded yet</h4>"
    refute_includes pending, "Decided Act"
    assert_includes li(decided, "Decided Act"),
                    "On motion to suspend the rules &amp; pass the bill: Agreed to by voice vote, Nov. 10, 2026"
  end

  # The home page passes each item's place to start rows past its third
  # hidden; this page doesn't, so every item shows.
  def test_no_item_starts_hidden
    assert_operator page.scan('<li class="vote-item"').size, :>, 3
    refute_match(/<li class="vote-item"[^>]* hidden>/, page)
  end

  def test_an_item_with_no_bill_type_or_link_is_unlinked
    item = li(week("2026-11-09"), "Unnumbered resolution")
    assert_includes item, %(<div class="unlinked">)
    assert_includes item, "H. Res. ___"
    refute_includes item, "<a "
  end

  def li(html, title) = html[/<li class="vote-item"[^>]*>(?:(?!<\/li>).)*#{Regexp.escape(title)}.*?<\/li>/m]

  def test_an_item_with_no_label_shows_no_empty_kicker_or_separator
    house = li(week("2026-11-09"), "House item with no label")
    refute_includes house, "kicker"
    senate = li(week("2026-11-16"), "Senate item with no label")
    assert_includes senate, %(<span class="small soft">On the Cloture Motion</span>)
  end

  def test_cloture_motions_sit_in_the_week_the_senate_next_convenes
    refute_includes week("2026-11-09"), "Senate: cloture motions filed"
    next_week = week("2026-11-16")
    assert_includes next_week, "Cloture filed Nov. 12, 2026"
    assert_includes next_week, "On the Cloture Motion · PN1272-3"
    assert_includes next_week, "On the Cloture Motion · Amendment to H.R. 2347"
    assert_includes page, "The Senate is scheduled to convene Monday, Nov. 16, 2026, at 3 p.m. ET."
  end

  def test_the_senate_note_gives_cloture_timing_from_procedures_yml
    cloture = ProcedureTest::PROCEDURES["questions"].find { |q| q["key"] == "cloture" }
    refute_empty cloture["timing"].to_s
    assert_includes page, "#{cloture["definition"]} #{cloture["timing"]} Source:"
  end

  # The streams moved to /watch/; old links to #live still land on a pointer there.
  def test_the_live_section_points_to_the_watch_page
    live = page[%r{<section id="live".*?</section>}m]
    assert_includes live, '<a class="link" href="/watch/">Watch live</a>'
    assert_includes page, '<a href="/watch/">Watch live</a>'
  end
end

class ScheduleCalendarTest < Minitest::Test
  FRIDAY = Date.new(2026, 11, 13)

  def vote(id, date, chamber, roll)
    { "vote_id" => id, "vote_date" => date, "chamber" => chamber, "roll_number" => roll,
      "url" => "/votes/#{id}/", "measure_label" => "H.R. #{roll}", "question" => "On Passage",
      "result_label" => "Passage: Passed" }
  end

  def item(chamber, id, week: nil, vote_id: nil)
    { "chamber" => chamber, "item_id" => id, "week_date" => week, "vote_id" => vote_id,
      "category" => "Items that may be considered under suspension of the rules" }
  end

  def calendar(items, votes, now = FRIDAY, convene = "2026-11-16T15:00:00")
    view = Yan.schedule_view({ "items" => items, "senate_next_convene_et" => convene }, {}, now)
    Yan.schedule_calendar(view, votes, now, convene)
  end

  def week(cal, date) = cal["weeks"].find { |w| w["week_date"] == date }

  def test_weeks_run_from_two_back_through_the_latest_scheduled_week
    cal = calendar([item("house", "a", week: "2026-11-16")], [])
    assert_equal %w[2026-10-26 2026-11-02 2026-11-09 2026-11-16], cal["weeks"].map { |w| w["week_date"] }
    assert_equal ["Oct. 26", "Nov. 2", "This week", "Next week"], cal["weeks"].map { |w| w["tab"] }
    assert_equal "2026-11-09", cal["default_week"]
  end

  def test_roll_calls_go_on_their_day_in_roll_order
    cal = calendar([], [vote("h2", "2026-11-10", "house", 316), vote("h1", "2026-11-10", "house", 315),
                        vote("s1", "2026-11-12", "senate", 262), vote("old", "2026-09-01", "house", 1)])
    days = week(cal, "2026-11-09")["days"]
    assert_equal %w[Mon Tue Wed Thu Fri], days.map { |d| d["weekday"] }
    assert_equal ["H.R. 315", "H.R. 316"], days[1]["house"].map { |v| v["label"] }
    assert_equal ["/votes/s1/"], days[3]["senate"].map { |v| v["url"] }
    assert_equal 3, week(cal, "2026-11-09")["roll_calls"]
    assert_equal %w[past past past past today], days.map { |d| d["when"] }
  end

  def test_weekend_days_only_when_something_is_on_them
    cal = calendar([], [vote("s1", "2026-11-07", "senate", 250)], FRIDAY, "2026-11-15T13:00:00")
    assert_equal %w[Mon Tue Wed Thu Fri Sat], week(cal, "2026-11-02")["days"].map { |d| d["weekday"] }
    sunday = week(cal, "2026-11-09")["days"].last
    assert_equal ["Sun", "1 p.m. ET"], sunday.values_at("weekday", "convene")
  end

  def test_pending_items_sit_under_their_week
    cal = calendar([item("house", "a", week: "2026-11-09"), item("house", "b", week: "2026-11-09", vote_id: "h1"),
                    item("house", "c", week: "2026-11-16"), item("senate", "d")], [])
    assert_equal ["a"], week(cal, "2026-11-09")["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    assert_equal ["c"], week(cal, "2026-11-16")["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    # Pending cloture motions go in the week the Senate next convenes.
    assert_equal [[], ["d"]], [week(cal, "2026-11-09")["senate_pending"],
                               week(cal, "2026-11-16")["senate_pending"].map { |i| i["item_id"] }]
  end

  def test_house_items_decided_without_a_roll_call_are_listed_apart
    decided = { "decided_date" => "2026-11-10", "decided_question" => "On passage",
                "decided_outcome" => "Passed by voice vote" }
    items = [item("house", "a", week: "2026-11-09"), item("house", "b", week: "2026-11-09").merge(decided)]
    this_week = week(calendar(items, []), "2026-11-09")
    assert_equal ["a"], this_week["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    assert_equal [["b", "On passage: Passed by voice vote, Nov. 10, 2026"]],
                 this_week["house_decided"].map { |i| i.values_at("item_id", "decided_label") }
    assert_equal ["a"], Yan.schedule_view({ "items" => items }, {}, FRIDAY)["upcoming_house"].map { |i| i["item_id"] }
    # Like pending items, they drop off once the week's Friday has passed.
    assert_equal [], week(calendar(items, [], Date.new(2026, 11, 14), nil), "2026-11-09")["house_decided"]
  end

  def test_a_pro_forma_senate_session_is_labeled
    schedule = { "items" => [], "senate_next_convene_et" => "2026-11-16T15:00:00",
                 "floor_status" => { "senate" => { "next_convene_pro_forma" => true } } }
    view = Yan.schedule_view(schedule, {}, FRIDAY)
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET (pro forma session)", view["senate_next_convene"]
    cal = Yan.schedule_calendar(view, [], FRIDAY, "2026-11-16T15:00:00")
    assert_equal ["3 p.m. ET (pro forma session)"], cal["weeks"].flat_map { |w| w["days"] }.filter_map { |d| d["convene"] }
  end

  def test_past_weeks_list_nothing_pending
    cal = calendar([item("house", "a", week: "2026-11-02")], [], FRIDAY, nil)
    assert_equal [], week(cal, "2026-11-02")["house_pending"]
    saturday = calendar([item("house", "a", week: "2026-11-09")], [], Date.new(2026, 11, 14), nil)
    assert_equal [], week(saturday, "2026-11-09")["house_pending"]
    assert_equal ["d"], calendar([item("senate", "d")], [], FRIDAY, nil)["weeks"].last["senate_pending"].map { |i| i["item_id"] }
  end

  def test_a_convene_time_already_past_is_dropped
    cal = calendar([], [], FRIDAY, "2026-11-12T10:00:00")
    assert_equal "2026-11-09", cal["weeks"].last["week_date"]
    assert(cal["weeks"].flat_map { |w| w["days"] }.none? { |d| d["convene"] })
  end

  def test_a_convene_time_earlier_today_is_dropped_once_passed
    convenes = ->(cal) { cal["weeks"].flat_map { |w| w["days"] }.filter_map { |d| d["convene"] } }
    assert_equal ["3 p.m. ET"], convenes.call(calendar([], [], Time.new(2026, 11, 16, 14, 59), "2026-11-16T15:00:00"))
    assert_equal [], convenes.call(calendar([], [], Time.new(2026, 11, 16, 15, 1), "2026-11-16T15:00:00"))
  end

  def test_an_empty_schedule_still_lists_this_week_and_the_two_before
    cal = calendar([], [], FRIDAY, nil)
    assert_equal %w[2026-10-26 2026-11-02 2026-11-09], cal["weeks"].map { |w| w["week_date"] }
    assert_equal "2026-11-09", cal["default_week"]
    assert(cal["weeks"].all? { |w| w["house_pending"].empty? && w["senate_pending"].empty? && w["roll_calls"].zero? })
  end

  def test_weekend_opens_on_the_coming_week_when_it_has_something_listed
    saturday = Date.new(2026, 11, 14)
    assert_equal "2026-11-16", calendar([], [], saturday)["default_week"]
    assert_equal "2026-11-09", calendar([], [], saturday, nil)["default_week"]
    # A recess: the Senate next convenes weeks out, so open on this week.
    assert_equal "2026-11-09", calendar([], [], saturday, "2026-12-07T15:00:00")["default_week"]
  end

  def test_a_weekend_senate_session_keeps_the_page_on_this_week
    sunday = Date.new(2026, 11, 15)
    cal = calendar([item("house", "a", week: "2026-11-16"), item("senate", "d")], [], sunday, "2026-11-15T13:00:00")
    assert_equal "2026-11-09", cal["default_week"]
    this_week = week(cal, "2026-11-09")
    assert_equal ["Sun", "1 p.m. ET"], this_week["days"].last.values_at("weekday", "convene")
    assert_equal ["d"], this_week["senate_pending"].map { |i| i["item_id"] }
    assert_equal ["a"], week(cal, "2026-11-16")["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    # Once that session has convened, open on next week with the motions.
    later = calendar([item("house", "a", week: "2026-11-16"), item("senate", "d")], [],
                     Time.new(2026, 11, 15, 13, 30), "2026-11-15T13:00:00")
    assert_equal "2026-11-16", later["default_week"]
    assert_equal ["d"], week(later, "2026-11-16")["senate_pending"].map { |i| i["item_id"] }
    assert_nil week(later, "2026-11-09")["days"].last["convene"]
  end

  def test_without_a_convene_time_cloture_motions_go_in_the_opening_week
    saturday = Date.new(2026, 11, 14)
    cal = calendar([item("house", "a", week: "2026-11-16"), item("senate", "d")], [], saturday, nil)
    assert_equal "2026-11-16", cal["default_week"]
    assert_equal ["d"], week(cal, "2026-11-16")["senate_pending"].map { |i| i["item_id"] }
  end

  def test_a_day_spanning_two_sessions_lists_the_earlier_session_first
    v1 = vote("a", "2027-01-03", "house", 700).merge("congress" => 119, "session" => 2)
    v2 = vote("b", "2027-01-03", "house", 1).merge("congress" => 120, "session" => 1)
    cal = calendar([], [v2, v1], Date.new(2027, 1, 4), nil)
    sunday = week(cal, "2026-12-28")["days"].last
    assert_equal ["/votes/a/", "/votes/b/"], sunday["house"].map { |v| v["url"] }
  end

  def test_a_house_week_without_a_date_is_skipped
    view = { "house_weeks" => [{ "week_date" => nil, "groups" => [] }], "upcoming_senate" => [] }
    cal = Yan.schedule_calendar(view, [], FRIDAY, nil)
    assert_equal "2026-11-09", cal["weeks"].last["week_date"]
  end
end

# The home page's modules: closest votes, votes with members against their
# party's majority, this week's roll calls and the top policy areas.
class LiveFloorTest < Minitest::Test
  include SiteBuild

  def status(convened: nil, next_at: nil, pro_forma: nil)
    { "convened_at" => convened, "next_convene_at" => next_at, "next_convene_pro_forma" => pro_forma }
  end

  def test_a_line_per_chamber_from_its_convening_or_its_next
    lines = Yan.live_floor("senate" => status(next_at: "2026-11-16T15:00:00-05:00", pro_forma: false),
                           "house" => status(convened: "2026-11-17T12:00:04-05:00"))
    assert_equal %w[senate house], lines.map { |l| l["chamber"] }
    assert_equal ["Scheduled to convene at 3 p.m. ET", "Convened at noon ET"], lines.map { |l| l["label"] }
    assert_equal [false, true], lines.map { |l| l["in_session"] }
    assert_equal ["2026-11-16T15:00:00-05:00", "2026-11-17T12:00:04-05:00"], lines.map { |l| l["from"] }
    assert_equal ["https://www.senate.gov/floor/", "https://www.youtube.com/USHouseClerk/live"], lines.map { |l| l["watch_url"] }
  end

  # Summer time: the label stays in Eastern wall-clock time.
  def test_the_label_reads_in_eastern_time
    lines = Yan.live_floor("senate" => status(next_at: "2026-07-02T10:30:00-04:00"))
    assert_equal ["Scheduled to convene at 10:30 a.m. ET"], lines.map { |l| l["label"] }
  end

  def test_no_line_for_a_pro_forma_session_no_time_or_no_status
    assert_equal [], Yan.live_floor("senate" => status(next_at: "2026-11-17T10:00:00-05:00", pro_forma: true),
                                    "house" => status)
    assert_equal [], Yan.live_floor(nil)
    assert_equal [], Yan.live_floor("house" => status(convened: "not a time"))
  end

  # The convening wins: a pro forma next session doesn't hide a chamber in session.
  def test_a_convening_shows_even_with_a_pro_forma_next_session
    lines = Yan.live_floor("senate" => status(convened: "2026-11-17T10:00:00-05:00",
                                              next_at: "2026-11-20T11:00:00-05:00", pro_forma: true))
    assert_equal ["Convened at 10 a.m. ET"], lines.map { |l| l["label"] }
    assert_equal [true], lines.map { |l| l["in_session"] }
    assert_equal ["2026-11-17T10:00:00-05:00"], lines.map { |l| l["from"] }
  end

  def build(floor_status, youtube: "", page: "/index.html")
    schedule = { "items" => [], "floor_status" => floor_status }
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html",
               schedule: schedule, config: { "youtube_live_status" => youtube }).fetch(page)
  end

  # Lines start without .is-live: live-floor.js shows them from their time.
  def test_the_home_page_band_has_a_tab_filtered_line_per_chamber
    html = build({ "senate" => status(next_at: "2026-11-16T15:00:00-05:00", pro_forma: false),
                   "house" => status(convened: "2026-11-17T12:00:04-05:00") })
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, '<p class="live-line small" data-row data-chamber="senate" data-live-from="2026-11-16T15:00:00-05:00">'
    assert_includes band, '<p class="live-line small" data-row data-chamber="house" data-live-from="2026-11-17T12:00:04-05:00">'
    assert_includes band, "Scheduled to convene at 3 p.m. ET"
    senate, house = band.split('data-chamber="house"')
    assert_includes senate, '<span class="live-flag kicker"><span class="live-dot" aria-hidden="true"></span>Scheduled session</span>'
    refute_includes senate, "In session"
    assert_includes house, '<span class="live-flag kicker"><span class="live-dot pulse" aria-hidden="true"></span>In session</span>'
    refute_includes house, "Scheduled session"
    assert_includes band, '<a class="link" href="https://clerk.house.gov/FloorSummary">Floor summary</a>'
    refute_includes band, "is-live"
    assert_equal 2, band.scan('<a class="link" href="/watch/">All live streams</a>').size
    assert_includes html, '<script src="/assets/js/live-floor.js" defer></script>'
  end

  # A House line from a scheduled time only reads "Scheduled session", like the Senate's.
  def test_a_house_line_from_a_scheduled_time_reads_scheduled_session
    html = build({ "house" => status(next_at: "2026-11-18T10:00:00-05:00", pro_forma: false) })
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, 'data-chamber="house" data-live-from="2026-11-18T10:00:00-05:00"'
    assert_includes band, "Scheduled to convene at 10 a.m. ET"
    assert_includes band, '<span class="live-flag kicker"><span class="live-dot" aria-hidden="true"></span>Scheduled session</span>'
    refute_includes band, "In session"
    refute_includes band, 'data-chamber="senate"'
  end

  def test_no_band_or_script_without_a_line
    html = build({ "senate" => status, "house" => status })
    refute_includes html, "live-band"
    refute_includes html, "live-floor.js"
    refute_includes html, "youtube-live.js"
  end

  YT = "https://live.example.com/"

  # With the live-status Worker set, the home band always holds the YouTube
  # line, hidden until youtube-live.js hears the channel is live. No data-row,
  # so the chamber tabs never hide it.
  def test_the_home_band_holds_a_hidden_youtube_line_when_the_worker_is_set
    html = build({ "senate" => status, "house" => status }, youtube: YT)
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, %(<p class="live-line small" data-youtube-live="#{YT}" hidden>)
    assert_includes band, "Live on YouTube"
    assert_includes band, '<a class="link" href="https://www.youtube.com/@yeasandnaysdata" data-youtube-live-link>Watch on YouTube</a>'
    refute_includes band, "data-row"
    assert_includes html, '<script src="/assets/js/youtube-live.js" defer></script>'
    refute_includes html, "live-floor.js"
  end

  def test_the_youtube_line_follows_the_chamber_lines
    html = build({ "senate" => status(next_at: "2026-11-16T15:00:00-05:00", pro_forma: false), "house" => status },
                 youtube: YT)
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_operator band.index('data-chamber="senate"'), :<, band.index("data-youtube-live=")
    assert_includes html, "live-floor.js"
    assert_includes html, "youtube-live.js"
  end

  def pages(youtube)
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html",
               config: { "youtube_live_status" => youtube })
  end

  # Keep up's line and the privacy page's note on the check: only with the Worker set.
  def test_keep_up_and_privacy_mention_the_check_only_when_the_worker_is_set
    on = pages(YT)
    keep_up = on.fetch("/keep-up/index.html")
    assert_includes keep_up, %(<p data-youtube-live="#{YT}" hidden>)
    assert_includes keep_up, '<a href="https://www.youtube.com/@yeasandnaysdata" data-youtube-live-link>Watch on YouTube</a>'
    assert_includes keep_up, '<script src="/assets/js/youtube-live.js" defer></script>'
    assert_includes on.fetch("/privacy/index.html"), "Cloudflare Workers"

    off = pages("")
    refute_includes off.fetch("/keep-up/index.html"), "data-youtube-live"
    refute_includes off.fetch("/keep-up/index.html"), "youtube-live.js"
    refute_includes off.fetch("/privacy/index.html"), "Cloudflare Workers"
  end

  # /watch/ lists official streams only.
  def test_watch_has_no_youtube_line
    html = build({ "senate" => status(next_at: "2026-11-16T15:00:00-05:00", pro_forma: false), "house" => status },
                 youtube: YT, page: "/watch/index.html")
    assert_includes html, "live-band"
    refute_includes html, "data-youtube-live"
    refute_includes html, "youtube-live.js"
  end
end

# The home page's "Last met / Next meets" line per chamber.
class MeetingLinesTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 21, 12, 0, 0, "-05:00")

  def day(date, convened:, adjourned:, pro_forma: nil)
    { "date" => date, "congress" => 119, "convened_at" => convened, "adjourned_at" => adjourned, "pro_forma" => pro_forma }
  end

  def status(convened: nil, next_at: nil, pro_forma: nil)
    { "convened_at" => convened, "next_convene_at" => next_at, "next_convene_pro_forma" => pro_forma }
  end

  def test_last_adjourned_sitting_and_next_convening_per_chamber
    lines = Yan.meeting_lines(DAYS, STATUS, NOW)
    assert_equal %w[senate house], lines.map { |l| l["chamber"] }
    senate, house = lines
    assert_equal "Monday, Dec. 21, 2026 (pro forma)", senate["last"]
    assert_equal "Thursday, Dec. 24, 2026, at 7 a.m. ET (pro forma session)", senate["next"]
    assert_equal "Thursday, Dec. 17, 2026", house["last"]
    assert_nil house["next"]
  end

  def test_a_next_time_already_past_is_left_out
    lines = Yan.meeting_lines({}, { "house" => status(next_at: "2026-12-21T11:00:00-05:00") }, NOW)
    assert_equal [], lines
    lines = Yan.meeting_lines({}, { "house" => status(next_at: "2026-12-22T10:00:00-05:00", pro_forma: false) }, NOW)
    assert_equal [["house", nil, "Tuesday, Dec. 22, 2026, at 10 a.m. ET"]], lines.map { |l| l.values_at("chamber", "last", "next") }
  end

  # A time exactly at the build is still upcoming.
  def test_a_next_time_at_the_build_time_is_kept
    lines = Yan.meeting_lines(nil, { "house" => status(next_at: "2026-12-21T12:00:00-05:00") }, NOW)
    assert_equal ["Monday, Dec. 21, 2026, at noon ET"], lines.map { |l| l["next"] }
  end

  # Two sittings on one legislative day: the later convening wins. With no
  # floor status, the line has only "Last met".
  def test_same_day_sittings_and_a_last_only_line
    days = { "house" => [day("2025-01-03", convened: "2025-01-03T15:00:00-05:00", adjourned: "2025-01-03T18:00:00-05:00",
                             pro_forma: true),
                         day("2025-01-03", convened: "2025-01-03T12:00:00-05:00", adjourned: "2025-01-03T14:00:00-05:00")] }
    lines = Yan.meeting_lines(days, nil, NOW)
    assert_equal [["house", "Friday, Jan. 3, 2025 (pro forma)", nil]], lines.map { |l| l.values_at("chamber", "last", "next") }
  end

  # Summer time: the next time reads in Eastern wall-clock time.
  def test_next_time_reads_in_eastern_time
    lines = Yan.meeting_lines(nil, { "senate" => status(next_at: "2027-07-02T10:30:00-04:00") }, NOW)
    assert_equal "Friday, July 2, 2027, at 10:30 a.m. ET", lines.first["next"]
  end

  def test_no_line_without_data_or_with_bad_data
    assert_equal [], Yan.meeting_lines(nil, nil, NOW)
    assert_equal [], Yan.meeting_lines({ "house" => [day("2026-12-21", convened: nil, adjourned: nil)] }, nil, NOW)
    assert_equal [], Yan.meeting_lines({ "house" => [day("not a date", convened: nil, adjourned: "x")] }, nil, NOW)
  end

  def build(days, floor_status)
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html",
               schedule: { "items" => [], "floor_status" => floor_status }, session_days: days,
               time: "2026-12-21 12:00:00 -0500").fetch("/index.html")
  end

  def test_the_home_page_shows_a_tab_filtered_line_per_chamber
    html = build(DAYS, STATUS)
    band = html[%r{<section class="meet-band".*?</section>}m]
    senate, house = band.split('data-chamber="house"')
    assert_includes senate, '<p class="meet-line small nums" data-row data-chamber="senate">'
    assert_includes senate, "<span>Last met Monday, Dec. 21, 2026 (pro forma)</span>"
    assert_includes senate, "<span>Next meets Thursday, Dec. 24, 2026, at 7 a.m. ET (pro forma session)</span>"
    assert_includes house, "<span>Last met Thursday, Dec. 17, 2026</span>"
    refute_includes house, "Next meets"
  end

  def test_no_band_without_session_days_or_a_next_time
    html = build(nil, { "house" => status, "senate" => status })
    refute_includes html, "meet-band"
  end
end

# /watch/: every official live stream, linked out.
class WatchPageTest < Minitest::Test
  include SiteBuild

  def hearing(id, chamber, time, **rest)
    { "meeting_id" => id, "chamber" => chamber, "congress" => 119, "meeting_time_et" => time,
      "meeting_date" => time[0, 10], "meeting_type" => "Hearing", "meeting_status" => "scheduled",
      "title" => "Hearing #{id}", "building" => nil, "room" => nil, "url" => "https://www.congress.gov/event/#{id}",
      "committees" => [], "witnesses" => [] }.merge(rest.transform_keys(&:to_s))
  end

  def build(hearings: nil, status: MeetingLinesTest::STATUS, days: MeetingLinesTest::DAYS)
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "watch/index.html",
               schedule: { "items" => [], "floor_status" => status },
               session_days: days, hearings: hearings,
               time: "2026-12-21 12:00:00 -0500").fetch("/watch/index.html")
  end

  # No floor status or session days yet: the links still show, with no sittings or band.
  def test_the_floor_without_session_data
    html = build(status: nil, days: nil)
    floor = section(html, "floor")
    assert_includes floor, 'href="https://www.senate.gov/floor/"'
    refute_includes floor, "meet-line"
    refute_includes html, "live-band"
  end

  def test_a_canceled_hearing_today_is_listed_and_labeled
    html = build(hearings: [hearing("h-1", "house", "2026-12-21T10:00:00", meeting_status: "canceled")])
    committees = section(html, "committees")
    assert_includes committees, "Hearing h-1"
    assert_includes committees, "· Canceled"
    assert_includes committees, "Canceled ones are labeled."
  end

  def section(html, id) = html[%r{<section id="#{id}".*?</section>}m]

  def test_the_floor_links_each_chambers_official_pages_and_its_sittings
    html = build
    floor = section(html, "floor")
    %w[https://www.senate.gov/floor/ https://www.senate.gov/legislative/floor_activity_pail.htm
       https://www.youtube.com/USHouseClerk/live https://live.house.gov/
       https://clerk.house.gov/FloorSummary].each do |url|
      assert_includes floor, %(href="#{url}"), url
    end
    senate, house = floor.split('<h3 class="kicker">House</h3>')
    assert_includes senate, "<span>Next meets Thursday, Dec. 24, 2026, at 7 a.m. ET (pro forma session)</span>"
    assert_includes house, "<span>Last met Thursday, Dec. 17, 2026</span>"
    # The House is in session: the band shows it, without a link back to this page.
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, 'data-chamber="house" data-live-from="2026-12-21T09:00:00-05:00"'
    refute_includes band, "/watch/"
  end

  def test_todays_hearings_only_with_video_links
    html = build(hearings: [hearing("h-1", "house", "2026-12-21T10:00:00", video_url: "https://www.youtube.com/watch?v=abc"),
                            hearing("s-2", "senate", "2026-12-21T14:30:00"),
                            hearing("h-3", "house", "2026-12-22T10:00:00")])
    committees = section(html, "committees")
    assert_includes committees, "Hearing h-1"
    assert_includes committees, "Hearing s-2"
    refute_includes committees, "Hearing h-3"
    assert_equal 1, committees.scan(">Video</a>").size
    assert_includes committees, "Monday, Dec. 21, 2026"
  end

  def test_no_hearings_today_says_so
    html = build(hearings: [hearing("h-3", "house", "2026-12-22T10:00:00")])
    committees = section(html, "committees")
    assert_includes committees, "No open committee hearings or markups are listed on Congress.gov for Monday, Dec. 21, 2026."
    refute_includes committees, "Hearing h-3"
    assert_includes committees, 'href="/schedule/#committees"'
    assert_includes section(build, "committees"), "No open committee hearings"
  end

  def test_the_capitol_camera_links_the_senates_page
    assert_includes section(build, "capitol"), 'href="https://www.senate.gov/general/capcam.htm"'
  end
end

class SenateActionsTest < Minitest::Test
  include SiteBuild

  def action(label, date, method: "unanimous_consent", vote_id: nil, title: "A title")
    number = label.split.last
    { "action_id" => "119-s-#{number}:#{date}:passed", "action_date" => date, "congress" => 119,
      "bill_type" => "s", "bill_number" => number, "measure_label" => label, "title" => title, "kind" => "passed",
      "method" => method, "action_text" => "Passed Senate without amendment by Unanimous Consent.",
      "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/senate-bill/#{number}",
      "floor_log_url" => "https://www.senate.gov/legislative/LIS/floor_activity/x.xml", "vote_id" => vote_id }
  end

  # Newest first, as the export lists them.
  ACTIONS = [["S. 4", "2026-12-02"], ["S. 3", "2026-12-02"], ["S. 2", "2026-12-01"], ["S. 1", "2026-11-30"],
             ["S. 9", "2026-11-19"]].freeze

  def test_actions_by_day_with_the_latest_days_recent
    view = Yan.senate_actions(ACTIONS.map { |l, d| action(l, d) }, {})
    assert_equal [["2026-12-02", ["S. 4", "S. 3"]], ["2026-12-01", ["S. 2"]], ["2026-11-30", ["S. 1"]],
                  ["2026-11-19", ["S. 9"]]],
                 view["days"].map { |d| [d["date"], d["actions"].map { |a| a["measure_label"] }] }
    assert_equal %w[2026-12-02 2026-12-01 2026-11-30], view["recent"].map { |d| d["date"] }
    assert_equal [5, "2026-11-19"], [view["count"], view["since"]]
    assert_equal "Unanimous consent", view["days"].first["actions"].first["method_label"]
    # Before the pipeline first exports the log.
    assert_equal({ "days" => [], "recent" => [], "count" => 0, "since" => nil }, Yan.senate_actions(nil, {}))
  end

  def test_a_measure_with_a_roll_call_links_its_vote_page
    votes = { "h119-1-0001" => { "url" => "/votes/119/house/1/1/" } }
    view = Yan.senate_actions([action("S. 1", "2026-12-02", vote_id: "h119-1-0001"),
                               action("S. 2", "2026-12-02", vote_id: "h119-1-0099")], votes)
    assert_equal ["/votes/119/house/1/1/", nil], view["days"].first["actions"].map { |a| a["vote_url"] }
  end

  def test_page_activity_and_vote_path_show_the_actions_and_escape_titles
    doc = EscapingTest::DOC.merge("path" => { "track" => "law", "steps" => [
      { "key" => "passed_senate", "label" => "Passed Senate", "date" => "2026-12-02", "status" => "done",
        "current" => false, "anchor" => "second-chamber", "method" => "unanimous_consent" }
    ] })
    actions = [action("S. 7", "2026-12-02", title: ODD, vote_id: "h119-1-0001"),
               action("S. 8", "2026-12-01", method: "voice_vote")]
    vote = EscapingTest::VOTE.merge("measure_label" => "H.R. 1")
    built = build_site([EscapingTest::MEMBER], [[vote, doc]], senate_actions: actions)
    page = without_footer(built.fetch("/votes/senate-no-roll-call/index.html"))
    assert_includes page, "2 measures since Dec. 1, 2026."
    assert_includes page, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co"
    refute_includes page, "<ss>"
    assert_includes page, %(<a class="link" href="/votes/119/house/1/1/">Latest roll call on S. 7</a>)
    assert_includes page, "S. 8 · Voice vote"
    activity = built.fetch("/activity/index.html")
    assert_includes activity, 'id="senate-no-roll-call"'
    assert_includes activity, %(<a class="link" href="/votes/senate-no-roll-call/">All 2 since Dec. 1, 2026</a>)
    assert_includes built.fetch("/votes/index.html"), 'href="/votes/senate-no-roll-call/"'
    vote_page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes vote_page, %(By <a class="link" href="/how/dictionary/#unanimous_consent">unanimous consent</a>, no roll call)
  end

  def confirmation_day(date, nominations, nominees, military_nominations, military_nominees)
    { "date" => date, "congress" => 119, "nominations" => nominations, "nominees" => nominees,
      "military_nominations" => military_nominations, "military_nominees" => military_nominees,
      "floor_log_url" => "https://www.senate.gov/legislative/LIS/floor_activity/#{date}.xml" }
  end

  def test_voice_confirmations_total_the_days_with_comma_labels
    view = Yan.voice_confirmations([confirmation_day("2026-12-19", 148, 5210, 147, 5209),
                                    confirmation_day("2026-11-10", 177, 18_569, 170, 18_545)])
    assert_equal %w[2026-12-19 2026-11-10], view["days"].map { |d| d["date"] }
    assert_equal "5,210", view["days"].first["nominees_label"]
    assert_equal({ "nominations" => 325, "nominees" => 23_779, "military_nominations" => 317,
                   "military_nominees" => 23_754, "nominations_label" => "325", "nominees_label" => "23,779",
                   "military_nominations_label" => "317", "military_nominees_label" => "23,754" }, view["totals"])
    assert_equal "2026-11-10", view["since"]
    # Before the pipeline first exports the log.
    assert_equal [[], nil, 0], Yan.voice_confirmations(nil).values_at("days", "since").push(
      Yan.voice_confirmations(nil)["totals"]["nominations"])
  end

  def test_page_shows_the_voice_confirmations_by_day
    days = [confirmation_day("2026-12-19", 148, 5210, 147, 5209), confirmation_day("2026-01-06", 1, 1, 0, 0)]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], voice_confirmations: days)
    page = without_footer(built.fetch("/votes/senate-no-roll-call/index.html"))
    assert_includes page, "149 nominations naming 5,211 people since Jan. 6, 2026; 147 of the nominations, naming 5,209 people, were military."
    assert_includes page, %(<a class="link" href="https://www.senate.gov/legislative/LIS/floor_activity/2026-12-19.xml">Dec. 19, 2026</a>)
    assert_includes page, %(<td class="r">148</td><td class="r">147</td><td class="r">5,210</td><td class="r">5,209</td>)
    # With no log yet, the section says so.
    empty = without_footer(build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
                             .fetch("/votes/senate-no-roll-call/index.html"))
    assert_includes empty[/nominations-h.*/m], %(<p class="empty">None listed yet.</p>)
  end

  def test_board_today_lists_the_senate_actions_of_the_build_date_only
    days = Yan.senate_actions(ACTIONS.map { |l, d| action(l, d) }, {})["days"]
    today = Yan.board_today([], [], [], Time.new(2026, 12, 2, 18, 0, 0, "-05:00"), days)
    house, senate = today["chambers"]
    assert_equal [], house["senate_actions"]
    assert_equal ["S. 4", "S. 3"], senate["senate_actions"].map { |a| a["measure_label"] }
    assert_equal [], Yan.board_today([], [], [], Time.new(2026, 12, 3, 9, 0, 0, "-05:00"), days)["chambers"][1]["senate_actions"]
  end

  def test_board_today_screen_shows_the_first_three_without_links
    actions = %w[1 2 3 4].map { |n| action("S. #{n}", "2026-12-02", title: n == "1" ? ODD : "Title #{n}") }
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], senate_actions: actions,
                       time: Time.new(2026, 12, 2, 18, 0, 0, "-05:00"))
    board = built.fetch("/board/index.html")
    today = board[%r{data-screen="today".*?</section>}m]
    senate = today.split('<h3 class="board-sub">Senate</h3>').last
    assert_includes senate, "Passed without a roll call: 4</p>"
    assert_equal ["A bill to name the &quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co Post Office", "Title 2", "Title 3"],
                 senate.scan(%r{<span class="t">(.*?)</span>}).flatten
    assert_includes senate, "And 1 more."
    refute_includes senate, "floor_activity"
    assert_includes today, "bills and resolutions the Senate passed by unanimous consent or voice vote are from its daily floor log"
  end

  def test_path_steps_pass_only_known_methods
    steps = [{ "label" => "Passed Senate", "status" => "done", "method" => "voice_vote" },
             { "label" => "Passed House", "status" => "done", "method" => "<b>" }]
    assert_equal ["voice_vote", nil], Yan.bill_path_view({ "steps" => steps }).map { |s| s["method"] }
  end

  def test_no_log_yet_leaves_the_sections_out
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes built.fetch("/activity/index.html"), 'id="senate-no-roll-call"'
    refute_includes built.fetch("/votes/index.html"), 'href="/votes/senate-no-roll-call/"'
    assert_includes built.fetch("/votes/senate-no-roll-call/index.html"), "None listed yet."
  end
end
