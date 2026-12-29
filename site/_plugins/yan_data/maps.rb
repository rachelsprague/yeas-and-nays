# Part of _plugins/yan_data.rb (which loads every part): district and state maps.

module Yan
  # The /find/ district map: shapes from site/_maps/{congress}.json
  # (scripts/build_district_map.py), each paired with the district's current
  # representative. "people" holds what the map's card shows for each seat,
  # with the state's senators. Nil when there's no map for this Congress.
  def self.district_map(map, members)
    return nil unless map

    # The card's portrait comes from the ID; the initials show when there's none yet.
    card = ->(m) { { "name" => m["name"], "id" => m["bioguide_id"], "party" => m["party"], "initials" => m["initials"] } }
    current = members.select { |m| m["is_current"] && m["is_voting_member"] }
    reps = current.select { |m| m["chamber"] == "house" }.to_h { |m| [[m["state"], m["district"].to_i], m] }
    senators = current.select { |m| m["chamber"] == "senate" }.group_by { |m| m["state"] }

    people = {}
    districts = map["districts"].map do |d|
      seat = { "chamber" => "house", "state" => d["state"], "district" => d["district"] }
      key = seat(seat)
      rep = reps[[d["state"], d["district"]]]
      people[key] = { "where" => where(seat), "rep" => rep && card.call(rep),
                      "senators" => (senators[d["state"]] || []).map(&card),
                      "places" => d["places"] || [], "more_places" => d["more_places"].to_i }
      { "seat" => key, "d" => d["d"], "where" => people[key]["where"],
        "rep_name" => rep && rep["name"], "rep_party" => rep && rep["party"],
        "url" => rep ? rep["url"] : "/members/?state=#{d["state"]}" }
    end
    { "width" => map["width"], "height" => map["height"], "borders" => map["borders"],
      "cities" => map["cities"] || [], "districts" => districts,
      # Every "<" escaped, so nothing in a name can end or confuse the script tag.
      "people_json" => JSON.generate(people).gsub("<", "\\u003c") }
  end

  # Each ring of an SVG path written as "Mx yl dx dy dx dy ...z" (the map scripts'
  # only form), as absolute [x, y] points.
  def self.path_rings(d)
    d.to_s.split("M").reject(&:empty?).map do |ring|
      nums = ring.tr("lz", "  ").split.map(&:to_f)
      x = nums[0]
      y = nums[1]
      [[x, y]] + nums[2..].each_slice(2).map { |dx, dy| [x += dx, y += dy] }
    end
  end

  # [min_x, min_y, max_x, max_y] around rings' points.
  def self.rings_box(rings)
    pts = rings.flatten(1)
    xs = pts.map(&:first)
    ys = pts.map(&:last)
    [xs.min, ys.min, xs.max, ys.max]
  end

  def self.boxes_meet?(a, b)
    a[0] <= b[2] && b[0] <= a[2] && a[1] <= b[3] && b[1] <= a[3]
  end

  # Inside a shape of rings (even-odd, so holes count as outside). The maps'
  # rings end short of their first point ("z" closes them), so each ring's
  # closing edge is added here.
  def self.point_in_rings?(x, y, rings)
    rings.count do |ring|
      (ring + [ring.first]).each_cons(2).count do |(x1, y1), (x2, y2)|
        (y1 > y) != (y2 > y) && x < x1 + (y - y1) * (x2 - x1) / (y2 - y1)
      end.odd?
    end.odd?
  end

  MEMBER_MAP_PAD = 0.12  # space around the district or state, as a share of its larger side
  MEMBER_MAP_MIN = 300   # smallest view width, in map units, so a small district shows its surroundings
  MEMBER_MAP_WIDTH = 640.0 # the map's widest drawn size in px; sets label size without JS (member-map.js)
  MEMBER_MAP_LABEL = [70, 16] # px a city's dot must be from a kept one's (x, y), or its label is left out
  MEMBER_MAP_CHAR = 7 # rough px per label character, to leave out a label that would run off the map
  INSETS = %w[AK HI].freeze # drawn apart from the other states, so neither is anyone's neighbor

  # The /find/ map's districts (site/_maps) read once for member pages: each
  # district's rings, box and seat, and each city with the seat it's in.
  # Nil without the map.
  def self.member_map_index(map)
    return nil unless map

    districts = map["districts"].map do |d|
      rings = path_rings(d["d"])
      seat = { "chamber" => "house", "state" => d["state"], "district" => d["district"] }
      d.merge("rings" => rings, "box" => rings_box(rings), "seat" => seat(seat), "where" => where(seat))
    end
    cities = (map["cities"] || []).map do |c|
      home = districts.find do |d|
        boxes_meet?(d["box"], [c["x"], c["y"], c["x"], c["y"]]) && point_in_rings?(c["x"], c["y"], d["rings"])
      end
      c.merge("state" => home && home["state"], "seat" => home && home["seat"])
    end
    { "districts" => districts, "cities" => cities }
  end

  # A current member's map on their page: a view around the representative's
  # district or the senator's state, every district in it (the member's own
  # "on", the rest of their state "own", other states' faint), and labels for
  # their state's cities in view, the largest first, leaving out any that would
  # crowd a kept one (those in the member's district or state flagged "in").
  # For a House member, the district's largest places too. Nil for former
  # members and for seats the map doesn't cover (delegates).
  def self.member_map(m, index)
    return nil unless index && m["is_current"] && m["is_voting_member"]

    house = m["chamber"] == "house"
    mine = index["districts"].select { |d| d["state"] == m["state"] && (!house || d["district"].to_i == m["district"].to_i) }
    return nil if mine.empty?

    x0, y0, x1, y1 = mine.map { |d| d["box"] }.transpose.each_with_index.map { |vs, i| i < 2 ? vs.min : vs.max }
    pad = [x1 - x0, y1 - y0].max * MEMBER_MAP_PAD
    # A small district's view grows around its center to the smallest size.
    w = [x1 - x0 + 2 * pad, MEMBER_MAP_MIN].max
    h = [y1 - y0 + 2 * pad, MEMBER_MAP_MIN * 0.6].max
    vx = (x0 + x1 - w) / 2
    vy = (y0 + y1 - h) / 2
    view = [vx, vy, vx + w, vy + h]
    u = w / MEMBER_MAP_WIDTH

    inset = INSETS.include?(m["state"])
    shown = index["districts"].select do |d|
      boxes_meet?(d["box"], view) && (d["state"] == m["state"] || (!inset && !INSETS.include?(d["state"])))
    end
    seats = mine.map { |d| d["seat"] }
    kept = []
    index["cities"].each_with_index.sort_by { |c, i| [c["tier"].to_i, i] }.each do |c, _|
      reach = (8 + c["name"].to_s.length * MEMBER_MAP_CHAR) * u
      label = c["side"] == "left" ? [c["x"] - reach, c["y"], c["x"], c["y"]] : [c["x"], c["y"], c["x"] + reach, c["y"]]
      next unless c["state"] == m["state"] && label[0] >= view[0] && label[2] <= view[2] &&
                  c["y"] - 6 * u >= view[1] && c["y"] + 12 * u <= view[3]
      next if kept.any? { |k| (k["x"] - c["x"]).abs < MEMBER_MAP_LABEL[0] * u && (k["y"] - c["y"]).abs < MEMBER_MAP_LABEL[1] * u }

      kept << c
    end
    district = mine.first if house
    {
      "view_box" => [vx, vy, w, h].map { |v| v.round(1) }.join(" "),
      "u" => u.round(3),
      "districts" => shown.map do |d|
        { "d" => d["d"], "where" => d["where"],
          "class" => seats.include?(d["seat"]) ? "on" : (d["state"] == m["state"] ? "own" : "other") }
      end,
      "cities" => kept.map { |c| c.slice("name", "x", "y", "side").merge("in" => seats.include?(c["seat"])) },
      "places" => district ? district["places"] || [] : [],
      "more_places" => district ? district["more_places"].to_i : 0,
    }
  end

  TERRITORIES = %w[AS DC GU MP PR VI].freeze

  # The vote page map and by-state table for one vote. "seats" is what the map draws
  # (site/assets/js/vote-map.js): for each House seat ("KY-4", "WY") or Senate
  # state ("KY"), its members' marks in last-name order and a hover title. DC
  # and the territories aren't on the map (their delegates can't vote on the
  # House floor) but are in the table; "unmapped" counts them, with members of
  # no known state, for a note. Members are as of the vote (members_as_of).
  def self.state_map(chamber, positions, members_by_id, words)
    return nil if positions.empty?

    labels = { "yes" => words["yes"], "no" => words["no"], "present" => "Present", "not_voting" => "Not Voting" }
    house = chamber == "house"
    counts = Hash.new { |h, k| h[k] = Hash.new(0) }
    seats = {}
    unmapped = 0
    positions.sort_by { |id, _| [members_by_id.dig(id, "last_name").to_s, id] }.each do |id, raw|
      m = members_by_id[id] || {}
      kind = position_kind(raw)
      counts[m["state"]][kind] += 1 if STATE_NAMES.key?(m["state"])
      if !STATE_NAMES.key?(m["state"]) || TERRITORIES.include?(m["state"]) || (house && m["chamber"] != "house")
        unmapped += 1
        next
      end
      s = seats[house ? seat(m) : m["state"]] ||= { "where" => house ? where(m) : STATE_NAMES[m["state"]], "marks" => [], "who" => [] }
      s["marks"] << MARKS[kind]
      s["who"] << "#{member_name(m)} (#{m["party"]}), #{labels[kind]}"
    end
    seats = seats.transform_values { |s| { "marks" => s["marks"], "title" => "#{s["where"]}: #{s["who"].join("; ")}" } }
    {
      "chamber" => chamber, "unmapped" => unmapped,
      # Every "<" escaped, so nothing in a name can end or confuse the script tag.
      "seats_json" => JSON.generate(seats).gsub("<", "\\u003c"),
      # The text version: one row per state, by name.
      "table" => counts.sort_by { |state, _| STATE_NAMES[state] }.map do |state, c|
        { "name" => STATE_NAMES[state], "yes" => c["yes"], "no" => c["no"], "present" => c["present"], "not_voting" => c["not_voting"] }
      end
    }
  end
end
