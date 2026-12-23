# Part of _plugins/yan_data.rb (which loads every part): member page sections: policy areas, agreement, months and activity.

module Yan
  MEMBER_AREAS = 8

  # "Health" -> "health", "Armed Forces and National Security" -> "armed-forces-and-national-security".
  def self.area_slug(area) = area.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")

  # A member's bill list by CRS policy area, most first (ties by name), with bills
  # CRS hasn't assigned an area yet last. The first n rows show; the rest sit under
  # "more", unless that's only one or two. Each row's slug is the filter value its bills carry (b["area_slug"]),
  # and pct sizes its bar against the largest area.
  def self.member_areas(bills, n = MEMBER_AREAS)
    return nil if bills.nil? || bills.empty?

    counts = Hash.new(0)
    bills.each do |b|
      b["area"] = b["policy_area"].to_s.empty? ? "Not yet assigned" : b["policy_area"]
      b["area_slug"] = area_slug(b["area"])
      counts[b["area"]] += 1
    end
    unassigned = counts.delete("Not yet assigned")
    rows = counts.sort_by { |a, c| [-c, a] }
    rows << ["Not yet assigned", unassigned] if unassigned
    top = rows.map(&:last).max
    rows = rows.map { |a, c| { "area" => a, "slug" => area_slug(a), "count" => c, "pct" => (100.0 * c / top).round(1) } }
    # Folding away one or two areas saves no room.
    n = rows.size if rows.size <= n + 2
    { "shown" => rows.first(n), "more" => rows.drop(n) }
  end

  # The rows of our own in a member's votes by policy area (member_policy_area_stats),
  # linked to their dictionary entries; CRS areas link to their policy area page.
  VOTE_AREA_LINKS = { "rules" => "/how/dictionary/#rule", "nominations" => "/how/dictionary/#nomination" }.freeze

  # How a member voted by policy area in one Congress (members/{id}.json
  # votes_by_area): the export's rows, most roll calls first, with "Not yet assigned
  # by CRS" moved last. Each row links its area's page (only when one exists: its
  # slug is in area_slugs) or, for rules and nominations, the dictionary entry. The
  # first n rows show and the rest sit under "more", as in member_areas. nil when
  # the member has no such votes in that Congress.
  def self.member_vote_areas(groups, congress, area_slugs, n = MEMBER_AREAS)
    group = (groups || []).find { |g| g["congress"].to_i == congress.to_i }
    return nil if group.nil? || group["areas"].empty?

    rows = group["areas"].map do |a|
      url = if a["area_kind"] == "policy_area"
              policy_area_url(a["area"]) if area_slugs.include?(area_slug(a["area"]))
            else
              VOTE_AREA_LINKS[a["area_kind"]]
            end
      a.merge("url" => url)
    end
    rows = rows.reject { |a| a["area_kind"] == "unassigned" } + rows.select { |a| a["area_kind"] == "unassigned" }
    kinds = rows.map { |a| a["area_kind"] }
    n = rows.size if rows.size <= n + 2
    # Which rows of our own there are, so the notes explain only those.
    { "shown" => rows.first(n), "more" => rows.drop(n),
      "has_rules" => kinds.include?("rules"), "has_nominations" => kinds.include?("nominations") }
  end

  # How often a senator voted the same way as each senator from their state who
  # served at the same time, in one Congress (members/{id}.json agreement): the
  # export's colleagues, most roll calls both voted on first, each with the
  # colleague's name, party and page. A colleague not on the site is left out. nil
  # when there is none (House members, or a senator with no shared roll calls).
  def self.member_agreement(groups, congress, members_by_id)
    group = (groups || []).find { |g| g["congress"].to_i == congress.to_i }
    rows = (group ? group["colleagues"] : []).filter_map do |c|
      colleague = members_by_id[c["bioguide_id"]]
      next unless colleague

      c.merge("name" => colleague["name"], "party" => colleague["party"], "url" => colleague["url"])
    end
    rows.empty? ? nil : rows
  end

  # ---- Policy area pages ----

  # "2026-03" for a vote.
  def self.month_of(v) = v["vote_date"].to_s[0, 7]

  # Each chamber and Congress's months, first roll call to last, as "YYYY-MM",
  # including months with none (an August recess).
  def self.chamber_months(votes)
    votes.group_by { |v| [v["chamber"], v["congress"].to_i] }.transform_values do |vs|
      month_span(vs.map { |v| month_of(v) })
    end
  end

  # Every "YYYY-MM" from the earliest of these to the latest.
  def self.month_span(months)
    first, last = months.map { |ym| Date.parse("#{ym}-01") }.minmax
    span = []
    while first <= last
      span << first.strftime("%Y-%m")
      first = first.next_month
    end
    span
  end

  # The months of every chamber a member has roll calls from in one Congress (two
  # for a member who moved between them), so their month charts count what their
  # Congress totals count. nil when none of those chambers has months.
  def self.member_chamber_months(list, months, congress)
    spans = list.map { |p| p["vote"]["chamber"] }.uniq.flat_map { |c| months[[c, congress]] || [] }
    spans.empty? ? nil : month_span(spans)
  end

  # A member's roll calls per month in one Congress: cast (any response but Not
  # Voting) and missed, over all of the given months, so a month before they took
  # office or with no roll calls shows none. Heights are percent of this member's
  # busiest month; labels name January and the first month's year.
  def self.member_months(list, months)
    return nil if months.nil? || list.empty?

    counts = Hash.new { |h, k| h[k] = { "cast" => 0, "missed" => 0 } }
    list.each { |p| counts[month_of(p["vote"])][p["position"] == "Not Voting" ? "missed" : "cast"] += 1 }
    top = [counts.values.map { |c| c["cast"] + c["missed"] }.max.to_i, 1].max
    rows = months.each_with_index.map do |ym, i|
      c = counts.fetch(ym, { "cast" => 0, "missed" => 0 })
      month_label(ym, i).merge("cast" => c["cast"], "missed" => c["missed"], "total" => c["cast"] + c["missed"],
                               "cast_pct" => (100.0 * c["cast"] / top).round(1),
                               "missed_pct" => (100.0 * c["missed"] / top).round(1))
    end
    { "months" => rows, "max" => top, "first" => rows.first["name"], "last" => rows.last["name"] }
  end

  # A member's Yea or Nay votes per month in one Congress where their caucus had a
  # majority (the basis of with_party_majority_pct): with that majority and against it,
  # over all of the given months. Each month is shown in full (percent of its own
  # votes), so months compare by rate; the counts go in the table. nil when no month
  # has such a vote.
  def self.member_majority_months(list, months)
    return nil if months.nil?

    counts = Hash.new { |h, k| h[k] = { "with" => 0, "against" => 0 } }
    list.each do |p|
      next unless p["majority"] && %w[yes no].include?(position_kind(p["position"]))

      counts[month_of(p["vote"])][p["against"] ? "against" : "with"] += 1
    end
    return nil if counts.empty?

    rows = months.each_with_index.map do |ym, i|
      c = counts.fetch(ym, { "with" => 0, "against" => 0 })
      total = c["with"] + c["against"]
      with_pct = total.zero? ? 0.0 : (100.0 * c["with"] / total).round(1)
      # Any vote against keeps a sliver for it, so the column doesn't round to 100% and overflow.
      with_pct = [with_pct, 99.9].min if c["against"].positive?
      month_label(ym, i).merge("with" => c["with"], "against" => c["against"], "total" => total,
                               "with_pct" => with_pct, "against_pct" => total.zero? ? 0.0 : (100 - with_pct).round(1))
    end
    { "months" => rows, "first" => rows.first["name"], "last" => rows.last["name"] }
  end

  # The caucus phrase a member's party-majority tile uses: the party for a D or R,
  # and for an independent the caucus they had on their counted votes (each vote's
  # caucus is as of its date), or, if that changed during the Congress, "the caucus
  # they belonged to at the time". Without counted votes, their current caucus; with
  # no caucus known at all, "the party".
  def self.majority_basis(m, list)
    return "the party" unless m["party"] == "I"

    caucuses = list.filter_map { |p| p["caucus"] if p["majority"] }.uniq
    return "the caucus they belonged to at the time" if caucuses.size > 1

    code = caucuses.first || m["caucus_party"]
    return "the party" if code.to_s.empty?

    "the #{CAUCUS_NAMES.fetch(code, code)} caucus"
  end

  ACTIVITY_WEEKS = 8 # the latest weeks with activity on a member page
  ACTIVITY_SHOWN = 4 # of those, shown before "Show more" (member-activity.js)

  # A week's counts line: "12 votes · 1 introduced · 4 cosponsored", none left out;
  # "2 votes against majority" for a week listed only for those votes.
  # member-activity.js writes the same line for the rows a filter leaves.
  def self.activity_counts(rows, against_only: false)
    votes = rows.count { |r| r["type"] == "vote" }
    return "#{votes} #{votes == 1 ? "vote" : "votes"} against majority" if against_only

    parts = []
    parts << "#{votes} #{votes == 1 ? "vote" : "votes"}" if votes.positive?
    %w[introduced cosponsored].each do |t|
      n = rows.count { |r| r["type"] == t }
      parts << "#{n} #{t}" if n.positive?
    end
    parts.join(" · ")
  end

  # A member's activity feed, newest week (Monday) first: their votes (list, newest
  # first, as for the page), the bills they introduced and the bills they cosponsored
  # on the date they signed on (a cosponsorship with no date yet is left out). The
  # latest ACTIVITY_WEEKS weeks with any activity are listed in full ("recent"); before
  # those, a week with votes against their caucus majority lists only those, so the
  # Against majority filter reaches back through all their votes.
  def self.member_activity(list, sponsored, cosponsored)
    order = { "vote" => 0, "introduced" => 1, "cosponsored" => 2 }
    rows = list.map { |p| { "type" => "vote", "date" => p["vote"]["vote_date"].to_s, "vote" => p["vote"], "p" => p } }
    rows += sponsored.filter_map { |b| { "type" => "introduced", "date" => b["introduced_date"], "bill" => b } if b["introduced_date"] }
    rows += cosponsored.filter_map { |b| { "type" => "cosponsored", "date" => b["cosponsored_date"], "bill" => b } if b["cosponsored_date"] }
    rows.each_with_index { |r, i| r["i"] = i }
    # Newest date first; on one day votes (in record order), then introduced, then cosponsored.
    rows.sort_by! { |r| [-Date.parse(r["date"]).jd, order[r["type"]], r["i"]] }
    weeks = rows.chunk { |r| week_of("vote_date" => r["date"]) }.to_a
    weeks.each_with_index.filter_map do |(monday, week_rows), i|
      recent = i < ACTIVITY_WEEKS
      week_rows = week_rows.select { |r| r["p"] && r["p"]["against"] } unless recent
      next if week_rows.empty?

      week_rows.each do |r|
        r.delete("i")
        r["kinds"] = r["p"] && r["p"]["against"] ? "vote against" : r["type"]
      end
      { "week" => monday.to_s, "label" => "Week of #{Filters.ap_date(monday)}", "recent" => recent,
        "counts" => activity_counts(week_rows, against_only: !recent), "rows" => week_rows }
    end
  end

  # A month chart column's labels for "YYYY-MM", the i-th month shown: its name
  # ("Oct. 2025"), initial, and year on January and the first month.
  def self.month_label(ym, i)
    year, month = ym.split("-").map(&:to_i)
    name = Filters::AP_MONTHS[month - 1]
    { "month" => ym, "name" => "#{name} #{year}", "initial" => name[0], "year" => (month == 1 || i.zero?) ? year : nil }
  end
end
