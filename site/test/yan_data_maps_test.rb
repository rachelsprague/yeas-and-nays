# Tests for _plugins/yan_data.rb: maps. Run all with `make sitetest`.

require_relative "yan_data_helper"

class DistrictMapTest < Minitest::Test
  MAP = { "width" => 100, "height" => 60, "borders" => "M0 0l1 1",
          "districts" => [{ "state" => "WY", "district" => 0, "d" => "M1 1l1 0 0 1z" },
                          { "state" => "KY", "district" => 4, "d" => "M2 2l1 0 0 1z",
                            "places" => %w[Lexington Frankfort], "more_places" => 3 },
                          { "state" => "KY", "district" => 5, "d" => "M3 3l1 0 0 1z" }] }.freeze

  def member(id, chamber, state, district = nil, name: id, current: true)
    { "bioguide_id" => id, "name" => name, "initials" => "#{id[0]}X", "url" => "/members/#{id}/", "party" => "R", "chamber" => chamber,
      "state" => state, "district" => district, "is_current" => current, "is_voting_member" => true }
  end

  def map(members = [])
    Yan.district_map(MAP, members)
  end

  def test_each_district_gets_its_current_representative_and_state_senators
    members = [member("H1", "house", "KY", 4), member("H0", "house", "KY", 4, current: false),
               member("S1", "senate", "KY"), member("S2", "senate", "KY"), member("W1", "house", "WY", 0)]
    m = map(members)
    assert_equal %w[WY KY-4 KY-5], m["districts"].map { |d| d["seat"] }
    ky4 = m["districts"][1]
    assert_equal ["Kentucky, 4th District", "H1", "/members/H1/"], ky4.values_at("where", "rep_name", "url")
    people = JSON.parse(m["people_json"])
    assert_equal({ "name" => "H1", "id" => "H1", "party" => "R", "initials" => "HX" }, people["KY-4"]["rep"])
    assert_equal %w[S1 S2], people["KY-4"]["senators"].map { |s| s["name"] }
    assert_equal ["Wyoming, At Large", "W1"], [people["WY"]["where"], people["WY"]["rep"]["name"]]
    assert_equal [%w[Lexington Frankfort], 3], people["KY-4"].values_at("places", "more_places")
    assert_equal [[], 0], people["WY"].values_at("places", "more_places")
  end

  def test_a_vacant_seat_links_to_the_state_list
    ky5 = map["districts"][2]
    assert_nil ky5["rep_name"]
    assert_equal "/members/?state=KY", ky5["url"]
    assert_nil JSON.parse(map["people_json"])["KY-5"]["rep"]
  end

  def test_names_cannot_close_the_script_tag
    json = map([member("H1", "house", "KY", 4, name: "</script><b>")])["people_json"]
    refute_includes json, "<"
    assert_equal "</script><b>", JSON.parse(json)["KY-4"]["rep"]["name"]
  end

  def test_no_map_for_the_congress
    assert_nil Yan.district_map(nil, [])
  end

  # Both committed maps: the 50 states' 435 seats, numbered as the member data numbers them.
  def test_committed_maps_have_every_seat
    %w[119 120].each do |congress|
      doc = JSON.parse(File.read(File.expand_path("../_maps/#{congress}.json", __dir__)))
      seats = doc["districts"].map { |d| [d["state"], d["district"]] }
      assert_equal 435, seats.uniq.size, congress
      assert_equal 50, seats.map(&:first).uniq.size, congress
      assert(seats.select { |_, n| n.zero? }.all? { |s, _| %w[AK DE ND SD VT WY].include?(s) }, congress)
      assert(doc["districts"].all? { |d| d["d"].start_with?("M") }, congress)
    end
  end

  # The vote pages' maps (scripts/build_vote_map.py) cover the same seats, keyed
  # by the seat codes Yan.state_map uses, and every state.
  def test_committed_vote_maps_match_the_district_maps
    %w[119 120].each do |congress|
      src = JSON.parse(File.read(File.expand_path("../_maps/#{congress}.json", __dir__)))
      doc = JSON.parse(File.read(File.expand_path("../assets/maps/#{congress}.json", __dir__)))
      seats = src["districts"].map { |d| Yan.seat("chamber" => "house", "state" => d["state"], "district" => d["district"]) }
      assert_equal seats.sort, doc["districts"].keys.sort, congress
      assert_equal (Yan::STATE_NAMES.keys - Yan::TERRITORIES).sort, doc["states"].keys.sort, congress
      assert([*doc["districts"].values, *doc["states"].values].all? { |d| d.start_with?("M") }, congress)
    end
  end
end

class MemberMapTest < Minitest::Test
  def square(x, y, s)
    "M#{x} #{y}l#{s} 0 0 #{s} -#{s} 0z"
  end

  # KY-4 and KY-5 side by side, Ohio's at-large seat north of them, and Hawaii's
  # inset just south (close enough to fall in a Kentucky view).
  MAP = {
    "width" => 9750, "height" => 6100,
    "districts" => [
      { "state" => "KY", "district" => 4, "d" => "M1000 1000l100 0 0 100 -100 0z", "places" => %w[Lexington], "more_places" => 2 },
      { "state" => "KY", "district" => 5, "d" => "M1100 1000l100 0 0 100 -100 0z" },
      { "state" => "OH", "district" => 0, "d" => "M1000 900l200 0 0 100 -200 0z" },
      { "state" => "HI", "district" => 1, "d" => "M1000 1150l50 0 0 30 -50 0z" },
    ],
    "cities" => [
      { "name" => "Lex", "x" => 1050, "y" => 1050, "tier" => 2 },
      { "name" => "Nearby", "x" => 1055, "y" => 1052, "tier" => 3 },  # crowds Lex: left out
      { "name" => "Pike", "x" => 1150, "y" => 1050, "tier" => 1 },
      { "name" => "Ohioville", "x" => 1050, "y" => 950, "tier" => 1 }, # another state: left out
    ],
  }.freeze

  def member(chamber, state, district = nil, current: true, voting: true)
    { "chamber" => chamber, "state" => state, "district" => district, "is_current" => current, "is_voting_member" => voting }
  end

  def index
    @index ||= Yan.member_map_index(MAP)
  end

  def test_path_rings_are_absolute_points
    assert_equal [[[1.0, 2.0], [4.0, 2.0], [4.0, 6.0]], [[0.0, 0.0], [1.0, 1.0]]], Yan.path_rings("M1 2l3 0 0 4zM0 0l1 1z")
  end

  def test_point_in_rings_counts_a_hole_as_outside
    rings = Yan.path_rings("#{square(0, 0, 10)}#{square(3, 3, 4)}")
    assert Yan.point_in_rings?(1, 1, rings)
    refute Yan.point_in_rings?(5, 5, rings)
    refute Yan.point_in_rings?(11, 5, rings)
  end

  # The triangle's hypotenuse is its closing edge ("z"), which a point's
  # rightward ray crosses.
  def test_point_in_rings_counts_the_closing_edge
    rings = Yan.path_rings("M0 0l10 0 0 10z")
    assert Yan.point_in_rings?(8, 2, rings)
    refute Yan.point_in_rings?(2, 8, rings)
  end

  # On the committed maps, cities near a district's closing edge land in the right seat.
  def test_committed_map_cities_are_in_their_districts
    map = JSON.parse(File.read(File.expand_path("../_maps/119.json", __dir__)))
    seats = Yan.member_map_index(map)["cities"].to_h { |c| [c["name"], c["seat"]] }
    assert_equal({ "New Orleans" => "LA-2", "Pearland" => "TX-22" }, seats.slice("New Orleans", "Pearland"))
  end

  # A label that would run past the view's right edge is left out; one drawn
  # left of its dot ("side": "left") is kept there.
  def test_labels_that_would_run_off_the_map_are_left_out
    map = MAP.merge("cities" => [{ "name" => "A long name for a place", "x" => 1180, "y" => 1050, "tier" => 1 },
                                 { "name" => "A long name for a place", "x" => 1180, "y" => 1080, "tier" => 1, "side" => "left" }])
    cities = Yan.member_map(member("house", "KY", 4), Yan.member_map_index(map))["cities"]
    assert_equal [["A long name for a place", 1080]], cities.map { |c| [c["name"], c["y"]] }
  end

  def test_cities_get_the_seat_they_are_in
    assert_equal ["KY-4", "KY-5", "OH"], index["cities"].values_at(0, 2, 3).map { |c| c["seat"] }
  end

  def test_a_representative_gets_their_district_marked_among_neighbors
    m = Yan.member_map(member("house", "KY", 4), index)
    assert_equal({ "Kentucky, 4th District" => "on", "Kentucky, 5th District" => "own", "Ohio, At Large" => "other" },
                 m["districts"].to_h { |d| [d["where"], d["class"]] })
    assert_equal [["Pike", false], ["Lex", true]], m["cities"].map { |c| [c["name"], c["in"]] }
    assert_equal [%w[Lexington], 2], m.values_at("places", "more_places")
    # A 100-unit district grows to the smallest view, around its center.
    assert_equal "900.0 960.0 300 180.0", m["view_box"]
  end

  def test_a_senator_gets_the_whole_state_marked
    m = Yan.member_map(member("senate", "KY"), index)
    assert_equal %w[on on other], m["districts"].map { |d| d["class"] }
    assert(m["cities"].all? { |c| c["in"] })
    assert_equal [[], 0], m.values_at("places", "more_places")
  end

  def test_an_inset_state_has_no_neighbors_and_is_no_ones
    refute_includes Yan.member_map(member("senate", "KY"), index)["districts"].map { |d| d["where"] }, "Hawaii, 1st District"
    assert_equal ["Hawaii, 1st District"], Yan.member_map(member("house", "HI", 1), index)["districts"].map { |d| d["where"] }
  end

  def test_no_map_for_former_members_delegates_or_unmapped_seats
    assert_nil Yan.member_map(member("house", "KY", 4, current: false), index)
    assert_nil Yan.member_map(member("house", "DC", 0, voting: false), index)
    assert_nil Yan.member_map(member("house", "KY", 9), index)
    assert_nil Yan.member_map(member("house", "KY", 4), nil)
    assert_nil Yan.member_map_index(nil)
  end
end

class PartyGridTest < Minitest::Test
  WORDS = { "yes" => "Yea", "no" => "Nay" }.freeze

  def party(p, yes: 0, no: 0, present: 0, not_voting: 0)
    { "party" => p, "name" => Yan::PARTY_NAMES[p], "yes" => yes, "no" => no, "present" => present,
      "not_voting" => not_voting, "other" => 0 }
  end

  def test_positions_fill_rows_in_order_yea_nay_present_not_voting
    g = Yan.party_grid([party("R", yes: 24, no: 2, not_voting: 1)], WORDS).first
    assert_equal [["yea", "Yea", 24], ["nay", "Nay", 2], ["nv", "Not Voting", 1]],
                 g["runs"].map { |r| r.values_at("mark", "label", "count") }
    nay = g["runs"][1]["cells"]
    assert_equal({ "x" => 24 * 12, "y" => 0 }, nay[0]) # last square of the first row
    assert_equal({ "x" => 0, "y" => 12 }, nay[1])       # wraps to the second row
    assert_equal [25 * 12 - 2, 2 * 12 - 2], g.values_at("width", "height")
  end

  def test_a_short_block_is_only_as_wide_as_its_squares
    g = Yan.party_grid([party("I", yes: 2)], WORDS).first
    assert_equal [22, 10], g.values_at("width", "height")
  end

  def test_rows_can_be_narrower
    g = Yan.party_grid([party("R", yes: 15)], WORDS, 14).first
    assert_equal({ "x" => 0, "y" => 12 }, g["runs"][0]["cells"][14]) # the 15th square starts row two
    assert_equal [14 * 12 - 2, 2 * 12 - 2], g.values_at("width", "height")
  end

  def test_board_senate_grid_puts_one_row_blocks_after_the_others
    by_party = [party("D", yes: 47), party("I", no: 2), party("R", yes: 1, no: 50)]
    grid = Yan.board_senate_grid(by_party, WORDS)
    assert_equal %w[D R I], grid.map { |g| g["party"] }
    assert_equal [4 * 12 - 2] * 2, grid.first(2).map { |g| g["height"] } # 14 to a row
  end

  def test_parties_with_no_members_recorded_are_left_out
    assert_equal ["D"], Yan.party_grid([party("D", no: 1), party("I")], WORDS).map { |g| g["party"] }
  end

  def test_no_grid_for_a_vote_by_candidate
    doc = { "positions" => { "A000001" => "Jeffries", "B000001" => "Johnson" },
            "party_totals" => { "D" => { "other" => 1 }, "R" => { "other" => 1 } },
            "against_party_majority" => [], "caucus_majority_position" => {}, "summary" => nil }
    assert_equal [], Yan.vote_view({}, doc, {})["party_grid"]
  end
end

class StateMapTest < Minitest::Test
  WORDS = { "yes" => "Aye", "no" => "No" }.freeze
  MEMBERS = {
    "A1" => { "official_full_name" => "Ann Able", "last_name" => "Able", "party" => "D", "chamber" => "house", "state" => "CA", "district" => 12 },
    "A2" => { "official_full_name" => "Bo Bell", "last_name" => "Bell", "party" => "R", "chamber" => "house", "state" => "WY", "district" => 0 },
    "A3" => { "official_full_name" => "Cy <Cole>", "last_name" => "Cole", "party" => "R", "chamber" => "house", "state" => "CA", "district" => 3 },
    "B1" => { "official_full_name" => "Di Dee", "last_name" => "Dee", "party" => "D", "chamber" => "house", "state" => "PR", "district" => 0 },
    "S1" => { "official_full_name" => "Ed Zee", "last_name" => "Zee", "party" => "R", "chamber" => "senate", "state" => "KY" },
    "S2" => { "official_full_name" => "Flo Ash", "last_name" => "Ash", "party" => "D", "chamber" => "senate", "state" => "KY" }
  }.freeze

  def seats(map)
    JSON.parse(map["seats_json"])
  end

  def test_house_seats_by_district_with_names_in_the_title
    map = Yan.state_map("house", { "A1" => "Aye", "A2" => "Not Voting", "A3" => "No" }, MEMBERS, WORDS)
    assert_equal({ "marks" => ["yea"], "title" => "California, 12th District: Ann Able (D), Aye" }, seats(map)["CA-12"])
    assert_equal({ "marks" => ["nv"], "title" => "Wyoming, At Large: Bo Bell (R), Not Voting" }, seats(map)["WY"])
    assert_equal "house", map["chamber"]
  end

  # S1's record is a senator's (their latest seat); the vote file gives the House seat held then.
  def test_a_member_now_in_the_senate_is_mapped_by_the_seat_held_then
    doc = { "members_as_of_vote" => { "S1" => { "chamber" => "house", "state" => "KY", "district" => 4, "party" => "D", "caucus_party" => "D" } } }
    map = Yan.state_map("house", { "A1" => "Aye", "S1" => "No" }, Yan.members_as_of(doc, MEMBERS), WORDS)
    assert_equal "Kentucky, 4th District: Ed Zee (D), No", seats(map)["KY-4"]["title"]
    assert_equal 0, map["unmapped"]
    assert_equal "senate", MEMBERS["S1"]["chamber"]
  end

  def test_a_senator_with_no_house_seat_on_record_stays_off_a_house_map_but_in_the_table
    map = Yan.state_map("house", { "A1" => "Aye", "S1" => "No" }, Yan.members_as_of({}, MEMBERS), WORDS)
    assert_equal ["CA-12"], seats(map).keys
    assert_equal 1, map["unmapped"]
    assert_equal ["California", "Kentucky"], map["table"].map { |r| r["name"] }
  end

  def test_senate_seats_by_state_in_last_name_order
    map = Yan.state_map("senate", { "S1" => "Guilty", "S2" => "Present" }, MEMBERS, { "yes" => "Guilty", "no" => "Not Guilty" })
    assert_equal({ "marks" => %w[present yea], "title" => "Kentucky: Flo Ash (D), Present; Ed Zee (R), Guilty" },
                 seats(map)["KY"])
    assert_equal [{ "name" => "Kentucky", "yes" => 1, "no" => 0, "present" => 1, "not_voting" => 0 }], map["table"]
  end

  def test_territories_and_unknown_states_are_off_the_map_but_territories_are_in_the_table
    map = Yan.state_map("house", { "A1" => "Aye", "B1" => "Aye", "Z9" => "No" }, MEMBERS, WORDS)
    assert_equal ["CA-12"], seats(map).keys
    assert_equal 2, map["unmapped"]
    assert_equal ["California", "Puerto Rico"], map["table"].map { |r| r["name"] }
  end

  def test_names_cannot_close_the_script_tag
    map = Yan.state_map("house", { "A3" => "No" }, MEMBERS, WORDS)
    refute_includes map["seats_json"], "<"
    assert_equal "California, 3rd District: Cy <Cole> (R), No", seats(map)["CA-3"]["title"]
  end

  def test_no_map_without_positions_or_for_a_vote_by_candidate
    assert_nil Yan.state_map("house", {}, MEMBERS, WORDS)
    doc = { "positions" => { "A1" => "Jeffries" }, "party_totals" => { "D" => { "other" => 1 } },
            "against_party_majority" => [], "caucus_majority_position" => {}, "summary" => nil }
    assert_nil Yan.vote_view({ "chamber" => "house" }, doc, MEMBERS)["state_map"]
  end
end
