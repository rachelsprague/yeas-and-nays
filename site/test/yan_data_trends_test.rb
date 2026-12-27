# Tests for _plugins/yan_data.rb: trends. Run all with `make sitetest`.

require_relative "yan_data_helper"

class PartyMajoritiesTest < Minitest::Test
  # A roll call with each caucus's Yea-Nay split, as votes.json carries it.
  def vote(chamber, key, d, r, carried: true, congress: 119, date: "2026-11-10")
    { "congress" => congress, "chamber" => chamber, "vote_date" => date, "carried" => carried,
      "procedure" => key && { "key" => key },
      "d_caucus_yeas" => d[0], "d_caucus_nays" => d[1], "r_caucus_yeas" => r[0], "r_caucus_nays" => r[1] }
  end

  def row(doc, chamber, key)
    doc["chambers"].find { |c| c["chamber"] == chamber }["rows"].find { |r| r["key"] == key }
  end

  def party(r, p)
    r["parties"].find { |x| x["party"] == p }
  end

  def test_opposite_sides_count_whose_majority_matched_the_result
    doc = Yan.party_majorities([
      vote("house", "passage", [200, 10], [5, 210], carried: true),   # D Yea, R Nay, carried: D matched
      vote("house", "passage", [200, 10], [5, 210], carried: false),  # same split, rejected: R matched
      vote("house", "passage", [3, 200], [210, 1], carried: true),    # D Nay, R Yea, carried: R matched
      vote("house", "passage", [200, 0], [200, 0], carried: true)     # both Yea: same side
    ])
    r = row(doc, "house", "passage")
    assert_equal [4, 3, 1], [r["roll_calls"], r["opposed"], r["agreed"]]
    assert_equal [1, 2], %w[D R].map { |p| party(r, p)["matched"] }
    assert_equal [33.3, 66.7], %w[D R].map { |p| party(r, p)["matched_pct"] }
    assert_equal %w[Democratic Republican].map { |n| "#{n} caucus" }, r["parties"].map { |x| x["name"] }
  end

  def test_a_tie_the_vice_president_broke_goes_by_the_official_result
    # 50-50: the Vice President isn't on the roll, so the caucus counts tie overall;
    # the result says the question carried, so the Yea majority's position matched.
    doc = Yan.party_majorities([vote("senate", "nomination", [0, 47], [50, 3], carried: true)])
    r = row(doc, "senate", "nomination")
    assert_equal [1, 0], [r["opposed"], r["agreed"]]
    assert_equal [0, 1], %w[D R].map { |p| party(r, p)["matched"] }
  end

  def test_unity_counts_votes_with_the_caucus_majority_where_it_had_one
    doc = Yan.party_majorities([
      vote("senate", "nomination", [40, 7], [50, 0]),
      vote("senate", "nomination", [20, 20], [1, 49]) # D even split: none of D's votes count
    ])
    r = row(doc, "senate", "nomination")
    d = party(r, "D")
    assert_equal [40, 47, 85.1], [d["with"], d["cast"], d["with_pct"]]
    rep = party(r, "R")
    assert_equal [99, 100, 99.0], [rep["with"], rep["cast"], rep["with_pct"]]
    # Both majorities voted Yea on the first; the even split leaves the second on neither side.
    assert_equal [0, 1], [r["opposed"], r["agreed"]]
  end

  def test_no_yes_or_no_result_or_no_majority_counts_on_neither_side
    doc = Yan.party_majorities([
      vote("house", nil, [0, 0], [0, 0], carried: nil),           # a quorum call
      vote("house", nil, [200, 10], [5, 210], carried: nil)       # no yes-or-no result
    ])
    r = row(doc, "house", "procedural")
    assert_equal [2, 0, 0], [r["roll_calls"], r["opposed"], r["agreed"]]
    assert_nil party(r, "D")["matched_pct"]
    # Unity doesn't need a result: the second roll call still counts.
    assert_equal [200, 210], [party(r, "D")["with"], party(r, "D")["cast"]]
  end

  def test_caucus_sides_one_definition_for_the_filter_and_the_page
    assert_equal "opposite", Yan.caucus_sides(vote("house", nil, [200, 10], [5, 210]))
    assert_equal "same", Yan.caucus_sides(vote("house", nil, [200, 0], [190, 20], carried: false))
    assert_nil Yan.caucus_sides(vote("house", nil, [100, 100], [5, 210]))           # D even split
    assert_nil Yan.caucus_sides(vote("house", nil, [0, 0], [0, 0]))                 # a quorum call
    assert_nil Yan.caucus_sides(vote("house", nil, [200, 10], [5, 210], carried: nil)) # no yes-or-no result
    assert_nil Yan.caucus_sides({ "carried" => true })                               # before the export has the counts
  end

  def test_rows_are_all_roll_calls_then_kinds_with_any_in_order
    doc = Yan.party_majorities([
      vote("house", "cloture", [1, 0], [0, 1]),
      vote("house", "passage", [1, 0], [0, 1]),
      vote("senate", "amendment", [1, 0], [0, 1])
    ])
    house = doc["chambers"].first
    assert_equal %w[all passage procedural], house["rows"].map { |r| r["key"] }
    assert_equal ["All roll calls", "Passage", "Procedural and other"], house["rows"].map { |r| r["label"] }
    assert_equal 2, house["rows"].first["opposed"]
    assert_equal %w[House Senate], doc["chambers"].map { |c| c["name"] }
  end

  def test_only_the_newest_congress_and_a_chamber_with_none_is_left_out
    doc = Yan.party_majorities([
      vote("senate", "passage", [1, 0], [0, 1], congress: 119, date: "2026-12-01"),
      vote("house", "passage", [1, 0], [0, 1], congress: 120, date: "2027-01-07"),
      vote("house", "passage", [1, 0], [0, 1], congress: 120, date: "2027-01-09")
    ])
    assert_equal 120, doc["congress"]
    assert_equal %w[house], doc["chambers"].map { |c| c["chamber"] }
    assert_equal %w[2027-01-07 2027-01-09], [doc["first_date"], doc["last_date"]]
  end

  def test_with_commas_filter_groups_thousands
    f = Object.new.extend(Yan::Filters)
    assert_equal ["0", "999", "1,000", "280,512"], [0, 999, 1000, 280_512].map { |n| f.with_commas(n) }
  end

  def test_nothing_before_the_export_carries_caucus_counts
    assert_nil Yan.party_majorities([])
    assert_nil Yan.party_majorities([{ "congress" => 119, "chamber" => "house", "vote_date" => "2026-11-10" }])
  end
end

class TrendsTest < Minitest::Test
  # One trends.json row: [opposed, agreed] roll calls with both majorities, and
  # [Not Voting, all] member positions; margins, roll calls in each of the five
  # margin ranges, left out as before the export carried them.
  def month(chamber, ym, roll_calls, majorities, positions, congress: 119, margins: nil)
    row = { "congress" => congress, "chamber" => chamber, "month" => "#{ym}-01", "roll_calls" => roll_calls,
            "both_majorities_votes" => majorities.sum, "majorities_opposed_votes" => majorities[0],
            "majorities_agreed_votes" => majorities[1],
            "member_positions" => positions[1], "not_voting_positions" => positions[0] }
    return row unless margins

    row.merge("margin_votes" => margins.sum).merge(Yan::TREND_MARGINS.map(&:first).zip(margins).to_h)
  end

  def test_margins_wait_for_the_export_to_carry_them
    refute Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175])])["margins"]
    assert Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175], margins: [1, 1, 1, 1, 1])])["margins"]
  end

  def test_margin_bands_are_shares_of_the_roll_calls_counted
    doc = Yan.trends([
      month("house", "2025-01", 9, [3, 1], [20, 2175], margins: [1, 3, 0, 2, 2]),
      month("house", "2025-03", 2, [1, 1], [4, 870], margins: [0, 0, 0, 0, 1])
    ])
    house = chamber(doc, "house")
    jan, feb, mar = house["months"]
    assert_equal [1, 2, 3, 4, 5], jan["margin_bands"].map { |b| b["band"] }
    assert_equal [12.5, 37.5, 0.0, 25.0, 25.0], jan["margin_bands"].map { |b| b["pct"] }
    assert_equal "Jan. 2025: 1 by 1 member, 3 by 2 to 5 members, 0 by 6 to 10 members, " \
                 "2 by 11 to 25 members, 2 by more than 25 members", jan["margin_tip"]
    assert_equal [0.0] * 5, feb["margin_bands"].map { |b| b["pct"] }
    assert_equal "Feb. 2025: no roll calls counted", feb["margin_tip"]
    assert_equal [0, 0, 0, 0, 100.0], mar["margin_bands"].map { |b| b["pct"] }
    assert_equal 9, house["totals"]["margin_votes"]
    assert_equal [1, 3, 0, 2, 3], house["margin_totals"].map { |b| b["count"] }
    assert_equal ["1 member", "More than 25 members"], house["margin_totals"].values_at(0, 4).map { |b| b["label"] }
  end

  def chamber(doc, name)
    doc["chambers"].find { |c| c["chamber"] == name }
  end

  def test_margin_labels_sit_at_their_bands_in_the_latest_month_counted
    doc = Yan.trends([
      month("house", "2025-01", 9, [3, 1], [20, 2175], margins: [0, 0, 0, 0, 1]),
      month("house", "2025-02", 10, [3, 1], [20, 2175], margins: [2, 2, 2, 2, 2]),
      month("house", "2025-03", 0, [0, 0], [0, 0], margins: [0, 0, 0, 0, 0])   # nothing counted: skipped
    ])
    labels = chamber(doc, "house")["margin_labels"]
    assert_equal [1, 2, 3, 4, 5], labels.map { |l| l["band"] }
    assert_equal "1 member", labels.first["label"]
    assert_equal [10.0, 30.0, 50.0, 70.0, 90.0], labels.map { |l| l["y"] }
  end

  def test_margin_labels_spread_apart_and_stay_inside_the_plot
    # Almost all "more than 25": the four thin bands crowd the foot of the column.
    doc = Yan.trends([month("house", "2025-01", 100, [3, 1], [20, 2175], margins: [1, 1, 1, 1, 96])])
    ys = chamber(doc, "house")["margin_labels"].map { |l| l["y"] }
    gap = Yan::TREND_LABEL_GAP
    assert_equal gap / 2, ys.first
    ys.each_cons(2) { |a, b| assert_operator b - a, :>=, gap - 0.05, ys.inspect }
    assert_operator ys.last, :<=, 100 - (gap / 2)
    # All "1 member": the labels crowd the top and are pushed back down.
    ys = chamber(Yan.trends([month("house", "2025-01", 4, [3, 1], [20, 2175], margins: [4, 0, 0, 0, 0])]),
                 "house")["margin_labels"].map { |l| l["y"] }
    assert_equal 100 - (gap / 2), ys.last
    ys.each_cons(2) { |a, b| assert_operator b - a, :>=, gap - 0.05, ys.inspect }
  end

  def test_no_margin_labels_before_the_export_counts_any
    assert_equal [], chamber(Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175])]), "house")["margin_labels"]
  end

  def test_majority_labels_sit_at_their_parts_in_the_latest_month_with_both_majorities
    doc = Yan.trends([
      month("house", "2025-01", 9, [1, 3], [20, 2175]),
      month("house", "2025-02", 10, [6, 4], [20, 2175]),
      month("house", "2025-03", 1, [0, 0], [0, 435])   # no roll call with both majorities: skipped
    ])
    labels = chamber(doc, "house")["majority_labels"]
    assert_equal [%w[with Opposite\ sides], ["against", "Same side"]], labels.map { |l| [l["part"], l["label"]] }
    assert_equal [30.0, 80.0], labels.map { |l| l["y"] }
  end

  def test_majority_labels_spread_apart_and_stay_inside_the_plot
    # All on opposite sides: "Same side" has no height and sits just inside the top.
    gap = Yan::TREND_LABEL_GAP
    ys = chamber(Yan.trends([month("house", "2025-01", 4, [4, 0], [20, 2175])]), "house")["majority_labels"].map { |l| l["y"] }
    assert_equal [50.0, 100 - (gap / 2)], ys
    # All on the same side: "Opposite sides" sits just inside the foot.
    ys = chamber(Yan.trends([month("house", "2025-01", 4, [0, 4], [20, 2175])]), "house")["majority_labels"].map { |l| l["y"] }
    assert_equal [gap / 2, 50.0], ys
    # A thin opposite-sides part: "Same side" is pushed up to keep a line apart.
    ys = chamber(Yan.trends([month("house", "2025-01", 100, [96, 4], [20, 2175])]), "house")["majority_labels"].map { |l| l["y"] }
    assert_operator ys[1] - ys[0], :>=, gap - 0.05, ys.inspect
    assert_operator ys[1], :<=, 100 - (gap / 2)
  end

  def test_no_majority_labels_without_both_majorities
    assert_equal [], chamber(Yan.trends([month("house", "2025-01", 1, [0, 0], [0, 435])]), "house")["majority_labels"]
  end

  def test_empty_months_are_flagged_for_each_chart
    doc = Yan.trends([
      month("house", "2025-01", 5, [3, 1], [20, 2175], margins: [1, 1, 1, 1, 1]),
      month("house", "2025-03", 1, [0, 0], [0, 435], margins: [0, 0, 0, 0, 0])   # a quorum call only
    ])
    jan, feb, mar = chamber(doc, "house")["months"]
    assert_equal [false, false, false], jan.values_at("majority_none", "not_voting_none", "margin_none")
    assert_equal [true, true, true], feb.values_at("majority_none", "not_voting_none", "margin_none")
    assert_equal [true, false, true], mar.values_at("majority_none", "not_voting_none", "margin_none")
  end

  def test_nothing_before_the_export
    assert_nil Yan.trends(nil)
    assert_nil Yan.trends([])
  end

  def test_house_comes_first_and_months_between_roll_calls_are_filled_in
    doc = Yan.trends([
      month("senate", "2025-01", 4, [1, 1], [10, 400]),
      month("house", "2025-03", 2, [1, 1], [4, 870]),
      month("house", "2025-01", 5, [3, 1], [20, 2175])
    ])
    assert_equal %w[house senate], doc["chambers"].map { |c| c["chamber"] }
    house = chamber(doc, "house")
    assert_equal ["Jan. 2025", "Feb. 2025", "March 2025"], house["months"].map { |r| r["name"] }
    feb = house["months"][1]
    assert_equal [0, 0, 0], feb.values_at("roll_calls", "both_majorities_votes", "member_positions")
    assert_equal [0.0, 0.0, nil, 0.0], feb.values_at("opposed_pct", "agreed_pct", "not_voting_pct", "not_voting_height")
    assert_equal "Feb. 2025: no roll calls with both majorities", feb["majority_tip"]
    assert_equal "Feb. 2025: no roll calls", feb["not_voting_tip"]
    assert_equal 7, house["totals"]["roll_calls"]
    assert_equal ["Jan. 2025", "March 2025"], house.values_at("first", "last")
  end

  def test_majority_columns_are_full_height_shares
    r = chamber(Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175])]), "house")["months"].first
    assert_equal [75.0, 25.0], r.values_at("opposed_pct", "agreed_pct")
    assert_equal "Jan. 2025: 3 on opposite sides, 1 on the same side", r["majority_tip"]
  end

  def test_a_lone_roll_call_on_either_side_keeps_a_sliver
    r = chamber(Yan.trends([month("house", "2025-01", 2001, [2000, 1], [0, 1])]), "house")["months"].first
    assert_equal [99.9, 0.1], r.values_at("opposed_pct", "agreed_pct")
    r = chamber(Yan.trends([month("house", "2025-01", 2001, [1, 2000], [0, 1])]), "house")["months"].first
    assert_equal [0.1, 99.9], r.values_at("opposed_pct", "agreed_pct")
    r = chamber(Yan.trends([month("house", "2025-01", 3, [3, 0], [0, 1])]), "house")["months"].first
    assert_equal [100.0, 0.0], r.values_at("opposed_pct", "agreed_pct")
  end

  def test_not_voting_shares_one_scale_across_chambers
    doc = Yan.trends([
      month("house", "2025-01", 1, [1, 0], [87, 2175]),   # 4.0%
      month("senate", "2025-01", 1, [1, 0], [9, 200])     # 4.5%: the highest, so the top is 5%
    ])
    assert_equal 5, doc["not_voting_top"]
    house = chamber(doc, "house")["months"].first
    assert_equal [4.0, 80.0], house.values_at("not_voting_pct", "not_voting_height")
    assert_equal "Jan. 2025: 87 Not Voting of 2,175 positions (4.0%)", house["not_voting_tip"]
    assert_equal [4.5, 90.0], chamber(doc, "senate")["months"].first.values_at("not_voting_pct", "not_voting_height")
  end

  def test_a_whole_percent_tops_the_scale_at_itself
    assert_equal 7, Yan.trends([month("house", "2025-01", 1, [1, 0], [7, 100])])["not_voting_top"]
  end

  def test_a_chamber_not_shown_doesnt_set_the_scale
    doc = Yan.trends([month("house", "2025-01", 1, [1, 0], [2, 100]), month("joint", "2025-01", 1, [1, 0], [50, 100])])
    assert_equal %w[house], doc["chambers"].map { |c| c["chamber"] }
    assert_equal 2, doc["not_voting_top"]
  end

  def test_the_scale_tops_at_one_percent_or_more
    assert_equal 1, Yan.trends([month("house", "2025-01", 1, [1, 0], [0, 435])])["not_voting_top"]
  end

  def test_a_month_two_congresses_share_is_counted_once_with_both
    doc = Yan.trends([
      month("house", "2027-01", 1, [0, 1], [5, 435], congress: 119),
      month("house", "2027-01", 9, [6, 2], [40, 3915], congress: 120)
    ])
    rows = chamber(doc, "house")["months"]
    assert_equal 1, rows.size
    assert_equal [10, 9, 6, 3, 4350, 45],
                 rows.first.values_at("roll_calls", "both_majorities_votes", "majorities_opposed_votes",
                                      "majorities_agreed_votes", "member_positions", "not_voting_positions")
  end
end

class VoteVolumeTest < Minitest::Test
  include SiteBuild

  def vote(chamber, date, key)
    { "chamber" => chamber, "vote_date" => date, "procedure" => key && { "key" => key } }
  end

  def test_kinds_group_procedure_keys_and_default_to_procedural
    assert_equal "passage", Yan.vote_kind("suspend")
    assert_equal "passage", Yan.vote_kind("veto_override")
    assert_equal "passage", Yan.vote_kind("expel")
    assert_equal "passage", Yan.vote_kind("censure")
    assert_equal "amendment", Yan.vote_kind("amendment")
    assert_equal "nomination", Yan.vote_kind("nomination")
    assert_equal "procedural", Yan.vote_kind("cloture")
    assert_equal "procedural", Yan.vote_kind("rule")
    assert_equal "procedural", Yan.vote_kind(nil) # a question with no definition
  end

  def test_every_grouped_key_is_in_procedures_yml
    keys = ProcedureTest::PROCEDURES["questions"].map { |q| q["key"] }
    assert_empty Yan::VOTE_KINDS.flat_map { |k| k["procedures"] } - keys
  end

  def test_weeks_run_monday_to_sunday_and_empty_weeks_are_kept
    vol = Yan.vote_volume([
      vote("senate", "2026-11-09", "cloture"),    # Monday
      vote("senate", "2026-11-15", "nomination"), # Sunday: same week
      vote("house", "2026-10-28", "passage")      # two weeks earlier
    ])
    assert_equal "2026-10-26", vol["first_week"]
    assert_equal "2026-11-09", vol["last_week"]
    house, senate = vol["chambers"]
    assert_equal %w[2026-10-26 2026-11-02 2026-11-09], senate["weeks"].map { |w| w["start"] }
    assert_equal [0, 0, 2], senate["weeks"].map { |w| w["total"] }
    assert_equal [1, 0, 0], house["weeks"].map { |w| w["total"] }
    assert_equal "Week of Nov. 2, 2026: no roll calls", senate["weeks"][1]["summary"]
    assert_equal "Week of Nov. 9, 2026: 2 roll calls · Nominations 1 · Procedural and other 1",
                 senate["weeks"][2]["summary"]
  end

  def test_segments_stack_from_the_bottom_in_kind_order_on_a_shared_scale
    votes = Array.new(3) { vote("house", "2026-11-10", "passage") } +
            Array.new(2) { vote("house", "2026-11-10", "recommit") } +
            Array.new(4) { vote("senate", "2026-11-10", "nomination") }
    vol = Yan.vote_volume(votes)
    assert_equal 5, vol["y_ticks"].last["value"] # busiest week 5, ticks of 5
    house = vol["chambers"].first["weeks"].first["segments"]
    # 40 units a vote; each segment gives up 1 unit to the gap above it.
    assert_equal [{ "kind" => "passage", "y" => 81.0, "h" => 119.0 },
                  { "kind" => "procedural", "y" => 1.0, "h" => 79.0 }], house
    assert_equal({ "passage" => 0, "amendment" => 0, "nomination" => 4, "procedural" => 0 },
                 vol["chambers"].last["totals"])
  end

  def test_a_chamber_with_no_votes_is_left_out_and_no_votes_means_no_chart
    assert_equal ["senate"], Yan.vote_volume([vote("senate", "2026-11-10", "cloture")])["chambers"].map { |c| c["chamber"] }
    assert_nil Yan.vote_volume([])
  end

  def test_month_ticks_label_january_with_its_year_and_july
    vol = Yan.vote_volume([vote("house", "2025-06-02", "passage"), vote("house", "2026-01-06", "passage")])
    assert_equal ["July", "Jan. 2026"], vol["x_ticks"].map { |t| t["label"] }.compact
    assert_equal 7, vol["x_ticks"].size # July through January
  end

  def test_a_small_segment_stays_above_the_baseline_and_inside_the_chart
    votes = [vote("house", "2026-11-10", "passage")] + Array.new(399) { vote("house", "2026-11-10", "recommit") }
    segments = Yan.vote_volume(votes)["chambers"].first["weeks"].first["segments"]
    assert_equal({ "kind" => "passage", "y" => 199.0, "h" => 1 }, segments.first) # half a unit tall by its count
    segments.each { |s| assert_operator s["y"] + s["h"], :<=, Yan::VOLUME_HEIGHT }
    # Last in a stack that reaches the top: the 1-unit minimum stops at the chart's edge.
    votes = Array.new(399) { vote("house", "2026-11-10", "passage") } + [vote("house", "2026-11-10", "recommit")]
    assert_equal 0, Yan.vote_volume(votes)["chambers"].first["weeks"].first["segments"].last["y"]
  end

  def test_tick_steps_grow_with_the_busiest_week
    { 20 => [0, 5, 10, 15, 20], 21 => [0, 10, 20, 30], 50 => [0, 10, 20, 30, 40, 50], 51 => [0, 20, 40, 60] }.each do |n, ticks|
      vol = Yan.vote_volume(Array.new(n) { vote("house", "2026-11-10", "passage") })
      assert_equal ticks, vol["y_ticks"].map { |t| t["value"] }
      # Evenly spaced, from the baseline up to the top edge.
      assert_equal ticks.map { |t| (Yan::VOLUME_HEIGHT * (1 - t.to_f / ticks.last)).round(1) }, vol["y_ticks"].map { |t| t["y"] }
    end
  end

  def test_the_week_of_dec_29_holds_the_january_tick
    vol = Yan.vote_volume([vote("house", "2025-12-29", "passage"), vote("house", "2026-01-06", "passage")])
    assert_equal [{ "pct" => 0.0, "label" => "Jan. 2026" }], vol["x_ticks"]
  end

  def test_activity_page_with_one_chamber_has_one_chart_and_no_shared_scale_note
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])["/activity/index.html"]
    assert_equal 1, html.scan('<figure class="vol"').size
    refute_includes html, "Both charts use the same scale"
  end

  def test_activity_page_draws_a_column_per_week_with_a_table
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])["/activity/index.html"]
    assert_equal 1, html.scan('<g class="wk"').size
    assert_includes html, "Show the House table by week"
    # The top gridline sits inside the chart, not 1px above it where it would be clipped.
    assert_includes html, '<rect class="grid" x="0" y="0"'
    # No policy_area in this export yet, so no policy area section.
    refute_includes html, "By policy area"
  end

  def test_activity_page_splits_into_tab_panels_and_points_to_the_schedule
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])["/activity/index.html"]
    assert_equal %w[overview votes], html.scan(/data-panel-tab="(\w+)"/).flatten
    assert_match %r{<div id="overview" data-panel>\s*<section class="section" aria-labelledby="totals-h">}, html
    # Kinds of vote moves to the Votes panel.
    assert_match %r{<div id="votes" data-panel>\s*<section class="section" aria-labelledby="kinds-h">}, html
    # Hearings and closed meetings are on /schedule/: links to their old
    # sections here land on a line that says so, outside the panels.
    head = html[%r{<section class="vote-head">.*?</section>}m]
    %w[committees hearings closed].each { |id| assert_includes head, %(id="#{id}"), id }
    assert_includes head, '<a class="link" href="/schedule/#committees">Schedule</a>'
    assert_includes html, '<script src="/assets/js/tabs.js" defer></script>'
  end
end

class PolicyVolumeTest < Minitest::Test
  include SiteBuild

  def vote(chamber, area, key = "passage", bill_type: "hr", measure: nil)
    { "chamber" => chamber, "vote_date" => "2026-11-10", "bill_type" => bill_type, "measure_number" => measure,
      "policy_area" => area, "procedure" => { "key" => key } }
  end

  def test_rows_for_votes_with_no_area
    assert_equal "Health", Yan.policy_row(vote("house", "Health"))
    assert_equal "Not yet assigned", Yan.policy_row(vote("house", nil))
    assert_equal "Not yet assigned", Yan.policy_row(vote("house", ""))
    # Cloture on a nomination counts with nominations, not under "No bill recorded".
    assert_equal "Nominations", Yan.policy_row(vote("senate", nil, "cloture", bill_type: nil, measure: "PN1181-7"))
    assert_equal "No bill recorded", Yan.policy_row(vote("senate", nil, "waive", bill_type: nil))
    assert_equal "No bill recorded", Yan.policy_row(vote("house", nil, "adjourn", bill_type: nil, measure: "ADJOURN"))
  end

  def test_no_section_until_the_export_carries_policy_area
    assert_nil Yan.policy_volume([{ "chamber" => "house", "vote_date" => "2026-11-10", "bill_type" => "hr" }])
  end

  def test_no_section_when_no_vote_has_an_area_to_draw
    assert_nil Yan.policy_volume([vote("senate", nil, "nomination", bill_type: nil, measure: "PN5"), vote("house", nil)])
  end

  def test_areas_by_total_on_a_shared_scale_with_unassigned_rows_counted_not_drawn
    votes = Array.new(2) { vote("house", "Taxation") } + [vote("senate", "Taxation", "cloture")] +
            Array.new(4) { vote("house", "Health", "amendment") } + [vote("senate", "Armed Forces", "rule")] +
            Array.new(9) { vote("senate", nil, "nomination", bill_type: nil, measure: "PN5") } +
            [vote("house", nil)]
    pv = Yan.policy_volume(votes)
    house, senate = pv["chambers"]
    # Health 4 and Taxation 3 (both chambers), then Armed Forces 1; ties would go by name.
    assert_equal ["Health", "Taxation", "Armed Forces"], house["rows"].map { |r| r["area"] }
    assert_equal 3, pv["area_count"]
    # The largest drawn bar is House Health (4); the 9 nominations don't set the scale.
    assert_equal [100.0, 50.0, 0.0], house["rows"].map { |r| r["pct"] }
    assert_equal [0.0, 25.0, 25.0], senate["rows"].map { |r| r["pct"] }
    assert_equal [{ "kind" => "procedural", "pct" => 100.0 }], senate["rows"][1]["segments"]
    assert_equal "Taxation, Senate: 1 roll call · Procedural and other 1", senate["rows"][1]["summary"]
    assert_equal "Armed Forces, House: no roll calls", house["rows"][2]["summary"]
    assert_equal [{ "area" => "Nominations", "counts" => "Senate 9" }, { "area" => "Not yet assigned", "counts" => "House 1" }],
                 pv["other"]
    assert_equal ["Health", "Taxation", "Armed Forces", "Nominations", "Not yet assigned"], pv["table"].map { |t| t["area"] }
    assert_equal({ "area" => "Taxation", "house" => 2, "senate" => 1, "total" => 3 }, pv["table"][1])
    # The legend has only kinds drawn on some area's bar: nominations have no area.
    assert_equal %w[passage amendment procedural], pv["kinds"].map { |k| k["key"] }
  end

  def test_activity_page_bars_match_the_area_table_with_zero_for_a_chamber_with_none
    areas = { "house" => [*%w[Health Health Health Taxation Taxation], nil], "senate" => %w[Taxation Taxation Energy] }
    fields = areas.flat_map { |chamber, list| list.map { |area| { "chamber" => chamber, "policy_area" => area } } } +
             # A Senate nomination and a Senate vote that records no bill.
             [{ "chamber" => "senate", "bill_type" => nil, "measure_number" => "PN5" }, { "chamber" => "senate", "bill_type" => nil }]
    votes = fields.each_with_index.map do |f, i|
      # Each on its own bill, so each counts under its own area.
      [EscapingTest::VOTE.merge("vote_id" => "#{f["chamber"][0]}119-1-#{i + 1}", "roll_number" => i + 1, "bill_number" => (i + 1).to_s).merge(f),
       EscapingTest::DOC]
    end
    pages = build_site([EscapingTest::MEMBER], votes, files: "*.{html,json}")
    html = pages["/activity/index.html"]
    # Each bar's count is the number of rows activity.js lists for it.
    listed = JSON.parse(pages.fetch("/activity/rollcalls.json"))["votes"]
    weeks = html.scan(/data-chamber="(\w+)" data-week="([^"]*)"[^>]*data-total="(\d+)"/)
    assert_equal %w[house senate], weeks.map(&:first).uniq
    weeks.each { |c, w, n| assert_equal n.to_i, listed.count { |v| v["c"] == c && v["w"] == w }, [c, w] }
    section = html[/<section class="section" aria-labelledby="area-h">.*?<\/section>/m]
    bars = section.scan(/data-chamber="(\w+)" data-area="([^"]*)"[^>]*data-total="(\d+)"/)
    bars.each { |c, a, n| assert_equal n.to_i, listed.count { |v| v["c"] == c && v["a"] == a }, [c, a] }
    rows = section.scan(%r{<tr><th scope="row">(?:<a class="link" href="[^"]*">)?([^<]*)(?:</a>)?</th><td class="r">(\d+)</td><td class="r">(\d+)</td><td class="r">(\d+)</td></tr>})
    # Taxation 4, Health 3, Energy 1: each area's House and Senate bars carry the counts in its table row, in the same order.
    # The votes with no area get table rows last but no bars, and are counted under the chart instead.
    assert_equal [["Taxation", "2", "2", "4"], ["Health", "3", "0", "3"], ["Energy", "0", "1", "1"],
                  ["Nominations", "0", "1", "1"], ["No bill recorded", "0", "1", "1"], ["Not yet assigned", "1", "0", "1"]], rows
    assert_equal rows[0, 3].flat_map { |a, h, s, _| [["house", a, h], ["senate", a, s]] }, bars
    assert_includes section.gsub(/\s+/, " "), "Not drawn above, as no policy area is recorded for them: " \
                                                "Nominations (Senate 1); No bill recorded (Senate 1); Not yet assigned (House 1)."
    # Areas with a page link to it; the rows with no area have none.
    assert_includes section, %(<th scope="row"><a class="link" href="/policy-areas/taxation/">Taxation</a></th>)
    assert_includes section, %(<th scope="row">Nominations</th>)
    assert_includes section, %(<a class="link" href="/policy-areas/">Policy areas</a>)
  end

  def test_activity_page_escapes_area_names
    v = EscapingTest::VOTE.merge("policy_area" => %q(Arts & "Culture" <x>))
    html = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]])["/activity/index.html"]
    assert_includes html, "By policy area"
    assert_includes html, "Arts &amp; &quot;Culture&quot; &lt;x&gt;"
    refute_includes html, "<x>"
  end
end

# /policy-areas/ and a page per area (Yan.policy_areas).
class PolicyAreasTest < Minitest::Test
  include SiteBuild

  def vote(id, chamber, area, number, date, roll, bill_type: "hr", measure: nil, title: "A bill", question: "On Passage")
    { "vote_id" => id, "congress" => 119, "chamber" => chamber, "session" => 2, "roll_number" => roll,
      "vote_date" => date, "vote_time_et" => "#{date}T12:00:00", "bill_type" => bill_type,
      "bill_number" => (number.to_s if bill_type), "measure_number" => measure,
      "measure_label" => measure || "H.R. #{number}", "measure_title" => title, "policy_area" => area,
      "question" => question, "url" => "/votes/119/#{chamber}/2/#{roll}/", "chamber_name" => chamber.capitalize }
  end

  def test_slug_and_url
    assert_equal "/policy-areas/science-technology-communications/", Yan.policy_area_url("Science, Technology, Communications")
    assert_nil Yan.policy_area_url("&&")
    assert_nil Yan.policy_area_url(nil)
  end

  def test_measures_once_each_newest_roll_call_first_by_area_alphabetically
    votes = [
      vote("h1", "house", "Taxation", 1, "2026-11-01", 10, title: ""),
      vote("h2", "house", "Taxation", 1, "2026-11-03", 12, title: "Tax Act"),
      vote("s1", "senate", "Taxation", 1, "2026-11-05", 4, title: "Tax Act"),
      vote("h3", "house", "Taxation", 2, "2026-11-04", 13),
      vote("h4", "house", "Health", 3, "2026-11-02", 11),
      # No page: a nomination, a vote that records no bill, a bill with no area yet.
      vote("s2", "senate", nil, nil, "2026-11-05", 5, bill_type: nil, measure: "PN5"),
      vote("s3", "senate", nil, nil, "2026-11-05", 6, bill_type: nil),
      vote("h5", "house", "", 4, "2026-11-05", 14)
    ]
    areas = Yan.policy_areas(Yan.measure_areas(votes))
    assert_equal %w[Health Taxation], areas.map { |a| a["area"] }
    tax = areas.last
    assert_equal({ "slug" => "taxation", "url" => "/policy-areas/taxation/", "measure_count" => 2, "roll_calls" => 4,
                   "house" => 3, "senate" => 1 }, tax.slice("slug", "url", "measure_count", "roll_calls", "house", "senate"))
    assert_equal [119], tax["congresses"].map { |c| c["congress"] }
    rows = tax["congresses"].first["measures"]
    # H.R. 1's latest roll call (Senate, Nov. 5) is newer than H.R. 2's (Nov. 4).
    assert_equal ["H.R. 1", "H.R. 2"], rows.map { |m| m["measure_label"] }
    # Its title is the first one not blank, and its latest roll call the Senate's.
    assert_equal "s1", rows.first["latest"]["vote_id"]
    assert_equal ["Tax Act", 3, 2, 1], rows.first.values_at("title", "roll_calls", "house", "senate")
    refute rows.first.key?("sort")
  end

  # CRS moved H.R. 1 from Health to Taxation: it's listed once, under Taxation,
  # with all three roll calls, including the one with no area recorded.
  def test_a_measure_goes_under_the_area_on_its_latest_roll_call_that_has_one
    votes = [vote("h1", "house", "Health", 1, "2026-11-01", 10),
             vote("h2", "house", "Taxation", 1, "2026-11-02", 11),
             vote("h3", "house", nil, 1, "2026-11-03", 12)]
    areas = Yan.policy_areas(Yan.measure_areas(votes))
    assert_equal [["Taxation", 1, 3]], areas.map { |a| a.values_at("area", "measure_count", "roll_calls") }
    assert_equal "h3", areas.first["congresses"].first["measures"].first["latest"]["vote_id"]
  end

  def test_caucus_majority_sides_count_every_roll_call_in_the_area
    split = { "carried" => true, "d_caucus_yeas" => 200, "d_caucus_nays" => 5, "r_caucus_yeas" => 3, "r_caucus_nays" => 210 }
    same = split.merge("r_caucus_yeas" => 210, "r_caucus_nays" => 3)
    votes = [vote("h1", "house", "Health", 1, "2026-11-01", 10).merge(split),
             vote("s1", "senate", "Health", 1, "2026-11-02", 3).merge(same),
             vote("h2", "house", "Health", 2, "2026-11-03", 11).merge(split),
             vote("h3", "house", "Health", 3, "2026-11-04", 12).merge(split, "carried" => nil), # neither side
             vote("h4", "house", "Taxation", 4, "2026-11-05", 13)]                             # no caucus counts
    areas = Yan.policy_areas(Yan.measure_areas(votes))
    assert_equal [["Health", 4, 2, 1], ["Taxation", 1, 0, 0]],
                 areas.map { |a| a.values_at("area", "roll_calls", "opposed", "agreed") }
  end

  def test_ties_go_by_chamber_then_vote_id_and_congresses_run_newest_first
    a = vote("h7", "house", "Health", 7, "2026-11-01", 5).merge("vote_time_et" => nil)
    b = vote("s7", "senate", "Health", 7, "2026-11-01", 5).merge("vote_time_et" => nil)
    old = vote("h118", "house", "Health", 9, "2024-05-01", 3).merge("congress" => 118)
    [[a, b, old], [old, b, a]].each do |votes|
      area = Yan.policy_areas(Yan.measure_areas(votes)).first
      assert_equal [119, 118], area["congresses"].map { |c| c["congress"] }
      assert_equal "s7", area["congresses"].first["measures"].first["latest"]["vote_id"]
    end
  end

  def test_area_page_rows_name_the_question_and_both_chambers
    house = EscapingTest::VOTE.merge("policy_area" => "Health", "measure_label" => "H.R. 1", "bill_number" => "1",
                                     "question" => "On Motion to Suspend the Rules and Pass", "yea_count" => 394, "nay_count" => 6)
    senate = house.merge("vote_id" => "s119-1-0002", "chamber" => "senate", "roll_number" => 2, "vote_date" => "2025-01-04",
                         "question" => "On the Motion to Proceed", "result" => "Motion to Proceed Rejected",
                         "yea_count" => 48, "nay_count" => 51)
    page = build_site([EscapingTest::MEMBER], [[senate, EscapingTest::DOC], [house, EscapingTest::DOC]])
           .fetch("/policy-areas/health/index.html")
    assert_includes page, "1 measure · 2 roll calls (House 1, Senate 1)"
    assert_includes page, "H.R. 1 · 2 roll calls: House 1, Senate 1"
    assert_includes page, %(Latest roll call: <a class="link" href="/votes/119/senate/1/2/">Senate, Jan. 4, 2025</a> · On the Motion to Proceed · Motion to Proceed Rejected · 48–51)
    senate_only = build_site([EscapingTest::MEMBER], [[senate, EscapingTest::DOC]]).fetch("/policy-areas/health/index.html")
    assert_includes senate_only, "1 measure · 1 roll call in the Senate"
  end

  def test_pages_link_from_index_activity_home_votes_list_and_vote_page
    v = EscapingTest::VOTE.merge("policy_area" => %q(Arts & "Culture" <x>), "measure_label" => "H.R. 1",
                                 "bill_number" => "1")
    built = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]])
    page = without_footer(built.fetch("/policy-areas/arts-culture-x/index.html"))
    assert_includes page, '<a href="/explore/" aria-current="page">Explore</a>'
    assert_includes page, %(<h1 class="vote-h">Arts &amp; &quot;Culture&quot; &lt;x&gt;</h1>)
    assert_includes page, "1 measure · 1 roll call in the House"
    assert_includes page, %(<h2 id="c-119" class="section-h sm">119th Congress</h2>)
    assert_includes page, %(<a class="link" href="/bills/119/hr-1/">A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office</a>)
    assert_includes page, %(Latest roll call: <a class="link" href="/votes/119/house/1/1/">House, Jan. 3, 2025</a>)
    refute_includes page, "<x>"
    refute_includes page, "<kk>"
    refute_includes page, "rules (resolutions"
    index = built.fetch("/policy-areas/index.html")
    assert_includes index, %(<a class="link" href="/policy-areas/arts-culture-x/">Arts &amp; &quot;Culture&quot; &lt;x&gt;</a>)
    assert_includes built.fetch("/activity/index.html"), %(href="/policy-areas/arts-culture-x/")
    assert_includes built.fetch("/index.html"), '<li><a href="/policy-areas/">'
    assert_includes built.fetch("/votes/index.html"), 'href="/policy-areas/"'
    # No caucus Yeas and Nays in this export: no caucus majority filter or columns.
    refute_includes built.fetch("/votes/index.html"), 'id="v-sides"'
    refute_includes index, "Caucus majorities"
    assert_includes built.fetch("/votes/119/house/1/1/index.html"),
                    %(Policy area: <a class="link" href="/policy-areas/arts-culture-x/">Arts &amp; &quot;Culture&quot; &lt;x&gt;</a>)
  end

  def test_rules_note_on_the_congress_page_only
    v = EscapingTest::VOTE.merge("policy_area" => "Congress", "measure_label" => "H.Res. 1", "bill_type" => "hres", "bill_number" => "1")
    page = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]]).fetch("/policy-areas/congress/index.html")
    assert_includes page, "rules (resolutions setting how a measure is debated) under this policy area"
    assert_includes page, %(<a class="link" href="https://www.congress.gov/bill/119th-congress/house-resolution/5">H.Res. 5</a>)
  end

  # A vote page's other measures in its area (Yan.related_measures): from its
  # Congress only, without its own measure, newest latest roll call first, at most 5.
  def test_related_measures_are_the_newest_others_in_the_area_from_the_votes_congress
    votes = (1..7).map { |n| vote("h#{n}", "house", "Health", n, "2026-11-%02d" % n, 10 + n) }
    votes << vote("h8", "house", "Health", 1, "2026-11-20", 30)     # H.R. 1's newest roll call
    votes << vote("h9", "house", "Taxation", 9, "2026-11-21", 31)   # another area
    votes << vote("h10", "house", "Health", 10, "2024-05-01", 3).merge("congress" => 118)
    by_slug = Yan.policy_areas(Yan.measure_areas(votes)).to_h { |a| [a["slug"], a] }
    on = ->(v) { v.merge("policy_area_page" => { "area" => v["policy_area"] }) }

    related = Yan.related_measures(on.call(votes[0]), by_slug)
    assert_equal ["Health", "/policy-areas/health/"], related.values_at("area", "url")
    assert_equal ["H.R. 7", "H.R. 6", "H.R. 5", "H.R. 4", "H.R. 3"], related["measures"].map { |m| m["measure_label"] }
    # H.R. 1's own rows stay out on each of its roll calls; the 118th's measure has only itself.
    assert_equal related, Yan.related_measures(on.call(votes[7]), by_slug)
    assert_nil Yan.related_measures(on.call(votes[9]), by_slug)
    assert_nil Yan.related_measures(on.call(votes[8]), by_slug)
    assert_nil Yan.related_measures(votes[0], by_slug)
  end

  # Names that share a slug share a page, under the name on its latest roll
  # call; a measure CRS moved is listed under the area it has now, even from
  # a vote on it recorded under the old one.
  def test_related_measures_follow_the_shared_page_and_the_measures_area_now
    votes = [vote("h1", "house", "health", 1, "2026-11-01", 10),
             vote("h2", "house", "Health", 2, "2026-11-02", 11),
             vote("h3", "house", "Taxation", 3, "2026-11-03", 12),
             vote("h4", "house", "Health", 3, "2026-11-04", 13)]
    by_slug = Yan.policy_areas(Yan.measure_areas(votes)).to_h { |a| [a["slug"], a] }
    on = ->(v, area) { v.merge("policy_area_page" => { "area" => area }) }

    related = Yan.related_measures(on.call(votes[0], "health"), by_slug)
    assert_equal "Health", related["area"]
    assert_equal ["H.R. 3", "H.R. 2"], related["measures"].map { |m| m["measure_label"] }
    # H.R. 3's Taxation-era vote is under Health now (Yan.measure_areas), without itself.
    assert_equal ["H.R. 2", "H.R. 1"],
                 Yan.related_measures(on.call(votes[2], "Health"), by_slug)["measures"].map { |m| m["measure_label"] }
  end

  def test_vote_page_lists_other_measures_in_its_area
    one = EscapingTest::VOTE.merge("policy_area" => "Health", "measure_label" => "H.R. 1", "bill_number" => "1")
    two = one.merge("vote_id" => "h119-1-0002", "roll_number" => 2, "vote_date" => "2025-01-04", "measure_label" => "H.R. 2",
                    "bill_number" => "2", "measure_title" => %q(A bill on "clinics" <c>), "question" => "On Motion to Recommit")
    built = build_site([EscapingTest::MEMBER], [[one, EscapingTest::DOC], [two, EscapingTest::DOC]])
    page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes page, %(<h2 id="related-h" class="section-h sm">Other measures in Health</h2>)
    assert_includes page, "with a roll call in the 119th Congress, newest roll call first."
    assert_includes page, %(<a class="link" href="/bills/119/hr-2/">A bill on &quot;clinics&quot; &lt;c&gt;</a>)
    assert_includes page, %(Latest roll call: <a class="link" href="/votes/119/house/1/2/">House, Jan. 4, 2025</a> · On Motion to Recommit)
    assert_includes page, %(<a class="more" href="/policy-areas/health/">All measures in Health →</a>)
    refute_includes page, "<c>"
    refute_includes page, "setting how a measure is debated"
    assert_includes assert_vote_toc_resolves(page), "related-h"
    assert_includes built.fetch("/votes/119/house/1/2/index.html"), %(<a class="link" href="/bills/119/hr-1/">)
    # Alone in its area: no section.
    alone = build_site([EscapingTest::MEMBER], [[one, EscapingTest::DOC]]).fetch("/votes/119/house/1/1/index.html")
    refute_includes alone, "related-h"
  end

  # CRS files House rules under Congress, so that area's list on a vote page is
  # mostly other rules; the section says so, as /policy-areas/congress/ does.
  def test_vote_page_notes_that_the_congress_area_holds_house_rules
    one = EscapingTest::VOTE.merge("policy_area" => "Congress", "measure_label" => "H.Res. 1", "bill_number" => "1")
    two = one.merge("vote_id" => "h119-1-0002", "roll_number" => 2, "vote_date" => "2025-01-04", "measure_label" => "H.Res. 2",
                    "bill_number" => "2")
    page = build_site([EscapingTest::MEMBER], [[one, EscapingTest::DOC], [two, EscapingTest::DOC]])
           .fetch("/votes/119/house/1/1/index.html")
    assert_includes page, %(<h2 id="related-h" class="section-h sm">Other measures in Congress</h2>)
    assert_includes page, "resolutions setting how a measure is debated) under this policy area, so a rule is listed here"
  end

  def test_no_area_yet_leaves_the_links_out
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    assert_includes built.fetch("/policy-areas/index.html"), "None listed yet."
    refute_includes without_footer(built.fetch("/votes/index.html")), 'href="/policy-areas/"'
    refute_includes built.fetch("/votes/119/house/1/1/index.html"), "Policy area:"
    refute_includes built.fetch("/votes/119/house/1/1/index.html"), "related-h"
    assert_equal ["/policy-areas/index.html"], built.keys.grep(%r{\A/policy-areas/})
  end
end
