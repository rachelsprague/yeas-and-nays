# Part of _plugins/yan_data.rb (which loads every part): the home page's modules and the board's vote screens.

module Yan
  HOME_ROWS = { "closest" => 3, "against" => 3 }.freeze
  HOME_DAYS = 30 # closest votes: the days ending on the newest vote's date
  HOME_WEEKS = 26 # this week's chart: weeks shown, ending with the newest
  SHARE_WORDS = { "1/2" => "a majority of those voting", "2/3" => "two-thirds of those voting",
                  "3/5" => "three-fifths of senators" }.freeze

  NEW_MEMBERS_DAYS = 100 # the new-members section: days shown, from the Congress's first day
  NEW_MEMBERS_SHOWN = 8 # each chamber's members shown before Show all

  # A Congress's first day: Jan. 3 of its first year (20th Amendment), as for every
  # Congress since the 74th.
  def self.congress_start(congress) = Date.new(1787 + (2 * congress.to_i), 1, 3)

  # Members new to their chamber in `congress`, for the home page: current members
  # whose first term in that chamber began on or after the Congress's first day (a
  # House member now in the Senate is a new senator; one returning after a gap is
  # not new). Senate, then House; each by state name, district, then name, split
  # into the first NEW_MEMBERS_SHOWN ("shown") and the rest ("more"). Shown
  # from the first day for NEW_MEMBERS_DAYS days; nil outside that window or with
  # no such members (a term's start is the Congress's first day even for a member
  # who took office later, so a special-election winner counts while it's shown).
  def self.new_members(members, congress, today)
    start = congress_start(congress)
    last = start + NEW_MEMBERS_DAYS - 1
    return nil unless today.between?(start, last)

    # A missing or malformed start date leaves the member out rather than failing the build.
    first_day = ->(m) { Date.iso8601(m["chamber_first_term_start"].to_s) rescue nil }
    fresh = members.select do |m|
      m["is_current"] && m["last_congress"].to_i == congress.to_i && (d = first_day.call(m)) && d >= start
    end
    chambers = %w[senate house].filter_map do |c|
      ms = fresh.select { |m| m["chamber"] == c }.sort_by do |m|
        [STATE_NAMES.fetch(m["state"], m["state"].to_s), m["district"].to_i,
         m["last_name"].to_s, m["first_name"].to_s, m["bioguide_id"]]
      end
      unless ms.empty?
        { "chamber" => c, "name" => CHAMBER_NAMES[c], "members" => ms,
          "shown" => ms.first(NEW_MEMBERS_SHOWN), "more" => ms.drop(NEW_MEMBERS_SHOWN) }
      end
    end
    return nil if chambers.empty?

    { "congress" => congress.to_i, "start" => start.iso8601, "until" => last.iso8601, "chambers" => chambers }
  end

  # The first n rows of each chamber, in the order given.
  def self.per_chamber(rows, n)
    seen = Hash.new(0)
    rows.select { |r| (seen[r["vote"]["chamber"]] += 1) <= n }
  end

  # Votes whose Yeas came nearest the Yeas needed to carry them (yeas_needed),
  # nearest first, then newest, with the words each vote recorded (Yea or
  # Aye). A tie the Vice President broke counts as nearest: yeas_needed
  # leaves the tie-breaking vote out, and the page names the tie-break
  # instead. Nil until the export carries yeas_needed.
  def self.closest_votes(votes, views = {}, n = HOME_ROWS["closest"])
    return nil unless votes.any? { |v| v.key?("yeas_needed") }

    through = votes.map { |v| Date.parse(v["vote_date"]) }.max
    since = through - (HOME_DAYS - 1)
    rows = votes.each_with_index.filter_map do |v, i|
      next unless v["yeas_needed"] && Date.parse(v["vote_date"]) >= since

      cast = v["yea_count"] + v["nay_count"]
      gap = v["tie_breaker_by"] ? 0 : (v["yea_count"] - v["yeas_needed"]).abs
      { "vote" => v, "gap" => gap, "order" => i,
        "needed" => v["yeas_needed"], "share" => SHARE_WORDS[v["required_share"]],
        "words" => views.dig(v["vote_id"], "words") || { "yes" => "Yea", "no" => "Nay" },
        "yea_pct" => (100.0 * v["yea_count"] / cast).round(1),
        "tick_pct" => [100.0 * v["yeas_needed"] / cast, 100].min.round(1) }
    end
    rows.sort_by! { |r| [r["gap"], r["order"]] }
    # "Oct. 14 through Nov. 12, 2026"; the first year too when they differ.
    from = Filters.ap_date(since)
    from = from.delete_suffix(", #{since.year}") if since.year == through.year
    { "since" => since.iso8601, "through" => through.iso8601,
      "range" => "#{from} through #{Filters.ap_date(through)}",
      "rows" => per_chamber(rows, n).map { |r| r.except("gap", "order") } }
  end

  # Votes the bot posts on which any member voted against their party's
  # majority, newest first, with the members' names when there are 1 to 5
  # (the bot's party-break line). Nil until the export carries bot_posts.
  def self.against_votes(votes, views, n = HOME_ROWS["against"])
    return nil unless votes.any? { |v| v.key?("bot_posts") }

    rows = votes.filter_map do |v|
      next unless v["bot_posts"] && v["against_party_majority_count"].to_i.positive?

      against = views.dig(v["vote_id"], "against") || []
      { "vote" => v, "count" => v["against_party_majority_count"],
        "names" => against.size.between?(1, 5) ? against : [] }
    end
    per_chamber(rows, n)
  end

  # The status board's breakdown screens: in each chamber (House, then Senate),
  # one per vote the bot posts (votes that decide a measure) taken on the build
  # date (`now`), in the order taken; on a day with none, just the newest one.
  # Only votes with a party grid count. Each is the vote's view, plus its
  # screen name and a caption: the newest keeps the chamber's name (so
  # ?screen=house still pins the latest), earlier ones add the roll number.
  # Empty until the export carries bot_posts.
  def self.board_breakdowns(votes, views, now)
    day = now.to_date.to_s
    %w[house senate].flat_map do |chamber|
      posted = votes.filter_map do |v|
        next unless v["chamber"] == chamber && v["bot_posts"]

        view = views[v["vote_id"]]
        view if view && !view["party_grid"].empty?
      end
      today = posted.select { |view| view["vote"]["vote_date"] == day }.reverse # the export is newest first
      breakdown_screens(chamber, today.empty? ? posted.first(1) : today, today.size)
    end
  end

  def self.breakdown_screens(chamber, shown, count)
    name = CHAMBER_NAMES[chamber]
    shown.each_with_index.map do |view, i|
      v = view["vote"]
      newest = i == shown.size - 1
      caption =
        if count.zero? then "The #{name}'s latest vote that decides a measure, the kind posted on Bluesky."
        elsif count == 1 then "The #{name}'s vote on #{Filters.ap_date(v["vote_date"])} that decides a measure, the kind posted on Bluesky."
        else "The #{name}'s #{Filters.ordinal(i + 1)} of #{count} votes on #{Filters.ap_date(v["vote_date"])} " \
             "that decide a measure, the kind posted on Bluesky, in the order taken."
        end
      screen = view.merge("screen" => newest ? chamber : "#{chamber}-#{v["roll_number"]}", "caption" => caption)
      if chamber == "senate" && view["by_party"]
        screen["party_grid"] = board_senate_grid(view["by_party"], view["words"])
      end
      screen
    end
  end

  # The Senate's party grid for the status board: rows of BOARD_SENATE_GRID_COLS,
  # with any party whose block fits on one row moved after the others (keeping
  # their order), so it sits under the larger blocks instead of between them.
  def self.board_senate_grid(by_party, words)
    grid = party_grid(by_party, words, BOARD_SENATE_GRID_COLS)
    one_row = ->(g) { g["height"] < GRID_PITCH }
    grid.reject(&one_row) + grid.select(&one_row)
  end

  # "Updated 3:05 p.m. ET, Nov. 30, 2026": when the site was built (site.time, Eastern).
  def self.updated_label(t) = "Updated #{clock_label(t.to_datetime)} ET, #{Filters.ap_date(t)}"

  # The newest week's roll calls by chamber, with bars for the HOME_WEEKS
  # weeks ending with it (heights in percent of the tallest), from vote_volume.
  def self.home_week(vol, weeks = HOME_WEEKS)
    return nil unless vol

    shown = vol["chambers"].map { |c| [c, c["weeks"].last(weeks)] }
    return nil if shown.empty?

    top = [shown.flat_map { |_, w| w.map { |x| x["total"] } }.max.to_i, 1].max
    first = shown.first[1].first["start"]
    {
      "start" => vol["last_week"], "first" => first,
      "chambers" => shown.map do |c, w|
        { "chamber" => c["chamber"], "name" => c["name"], "total" => w.last["total"],
          "label" => "#{c["name"]} roll calls per week, week of #{Filters.ap_date(first)} " \
                     "to week of #{Filters.ap_date(vol["last_week"])}: #{w.map { |x| x["total"] }.join(", ")}",
          "bars" => w.map { |x| { "pct" => (100.0 * x["total"] / top).round(1) } } }
      end
    }
  end
end
