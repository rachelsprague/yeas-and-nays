# Part of _plugins/yan_data.rb (which loads every part): /activity/ and /votes/parties/: roll calls by week, kind, policy area and caucus.

module Yan
  # Kinds of vote on the /activity/ charts, bottom of each stack first.
  # Questions group by their procedures.yml key; a key not listed here, or a
  # question with no definition, counts as procedural and other.
  VOTE_KINDS = [
    { "key" => "passage", "label" => "Passage",
      "procedures" => %w[passage suspend concur concur_amendment veto_override expel censure] },
    { "key" => "amendment", "label" => "Amendments", "procedures" => %w[amendment] },
    { "key" => "nomination", "label" => "Nominations", "procedures" => %w[nomination] },
    { "key" => "procedural", "label" => "Procedural and other", "procedures" => [] }
  ].freeze

  def self.vote_kind(procedure_key)
    (VOTE_KINDS.find { |k| k["procedures"].include?(procedure_key) } || VOTE_KINDS.last)["key"]
  end

  VOLUME_SLOT = 8 # chart units per week: a 6-unit bar and a 2-unit gap
  VOLUME_HEIGHT = 200 # px; the chart stretches to the page width, not its height

  # Roll calls per week (Monday to Sunday), by chamber and kind of vote, for
  # /activity/. Both chambers share the same weeks and scale, so
  # their bars compare. Weeks with no roll calls are kept, as gaps. Each week
  # carries its stacked segments (y from the top, in chart units) and a
  # one-line summary for the hover caption and the table.
  # A bar's counts by kind for the hover box (activity.js): "passage:4,procedural:5",
  # in VOTE_KINDS order, kinds with none left out.
  def self.kind_counts(counts)
    VOTE_KINDS.filter_map { |k| "#{k["key"]}:#{counts[k["key"]]}" if counts[k["key"]].positive? }.join(",")
  end

  # The Monday that starts a vote's week.
  def self.week_of(v)
    d = Date.parse(v["vote_date"])
    d - ((d.wday + 6) % 7)
  end

  def self.vote_volume(votes)
    return nil if votes.empty?

    week_of = method(:week_of)
    counts = Hash.new { |h, k| h[k] = Hash.new(0) }
    votes.each { |v| counts[[v["chamber"], week_of.call(v)]][vote_kind(v.dig("procedure", "key"))] += 1 }
    first, last = votes.map(&week_of).minmax
    weeks = first.step(last, 7).to_a
    top = counts.values.map { |c| c.values.sum }.max
    step = top > 50 ? 20 : top > 20 ? 10 : 5
    y_max = (top.to_f / step).ceil * step
    scale = VOLUME_HEIGHT.to_f / y_max

    chambers = CHAMBER_NAMES.filter_map do |chamber, name|
      totals = Hash.new(0)
      rows = weeks.each_with_index.map do |start, i|
        c = counts.fetch([chamber, start], Hash.new(0))
        y = VOLUME_HEIGHT.to_f
        segments = VOTE_KINDS.filter_map do |k|
          n = c.fetch(k["key"], 0)
          next if n.zero?

          totals[k["key"]] += n
          h = n * scale
          y -= h
          # A 1px surface gap above each segment; a single roll call stays visible,
          # rising from the segment's bottom so it never drops below the baseline.
          height = [h - 1, 1].max
          { "kind" => k["key"], "y" => [y + h - height, 0].max.round(1), "h" => height.round(1) }
        end
        total = c.values.sum
        parts = VOTE_KINDS.filter_map { |k| "#{k["label"]} #{c[k["key"]]}" if c[k["key"]].positive? }
        { "start" => start.iso8601, "x" => i * VOLUME_SLOT, "total" => total, "segments" => segments,
          "counts" => VOTE_KINDS.to_h { |k| [k["key"], c.fetch(k["key"], 0)] },
          "head" => "#{name} · week of #{Filters.ap_date(start)}", "kind_counts" => kind_counts(c),
          "summary" => "Week of #{Filters.ap_date(start)}: " +
            (total.zero? ? "no roll calls" : "#{total} roll call#{"s" unless total == 1} · #{parts.join(" · ")}") }
      end
      next if totals.empty?

      { "chamber" => chamber, "name" => name, "weeks" => rows, "total" => totals.values.sum,
        "totals" => VOTE_KINDS.to_h { |k| [k["key"], totals[k["key"]]] } }
    end

    {
      "kinds" => VOTE_KINDS.map { |k| k.slice("key", "label") },
      "chambers" => chambers, "width" => weeks.size * VOLUME_SLOT, "height" => VOLUME_HEIGHT,
      "first_week" => first.iso8601, "last_week" => last.iso8601,
      # Gridlines and their labels, bottom first; y in chart units from the top.
      "y_ticks" => (0..y_max).step(step).map { |n| { "value" => n, "y" => (VOLUME_HEIGHT - n * scale).round(1) } },
      # A tick at the week holding each month's 1st; January (with its year) and July are labeled.
      "x_ticks" => weeks.each_with_index.filter_map do |start, i|
        month = start + 6
        next unless month.day <= 7

        label = { 1 => "Jan. #{month.year}", 7 => "July" }[month.month]
        { "pct" => (100.0 * i / weeks.size).round(2), "label" => label }
      end
    }
  end

  # The caucuses, in the site's party order, and the prefix of their Yea and
  # Nay counts in votes.json (d_caucus_yeas).
  PARTY_KEYS = { "D" => "d", "R" => "r" }.freeze

  # A caucus's majority position from its Yeas and Nays: "yes", "no", or nil
  # on an even split (0-0 included), as int_caucus_majority decides it.
  def self.caucus_majority(yeas, nays)
    yeas > nays ? "yes" : nays > yeas ? "no" : nil
  end

  # Where the two caucuses' majorities stood on a roll call: "opposite" or
  # "same", or nil without a yes-or-no result or when either caucus had no
  # majority position (an even split, no Yea or Nay votes). The one definition
  # behind /votes/parties/, the /votes/ filter and the /policy-areas/ table.
  def self.caucus_sides(v)
    return nil if v["carried"].nil?

    d, r = PARTY_KEYS.values.map { |key| caucus_majority(v["#{key}_caucus_yeas"].to_i, v["#{key}_caucus_nays"].to_i) }
    return nil unless d && r

    d == r ? "same" : "opposite"
  end

  def self.share(part, whole)
    whole.positive? ? (100.0 * part / whole).round(1) : nil
  end

  # One row of the party majorities page: the roll calls given, counted for
  # both caucuses (independents with the caucus they belong to, as the export
  # counts them).
  # - opposed / agreed: roll calls with a yes-or-no result on which both
  #   caucuses had a majority position, on opposite sides or the same side.
  # - matched: of the opposed ones, those where the caucus's majority
  #   position matched the result (Yea when the question carried, Nay when it
  #   didn't). Exactly one caucus matches on each, so the two add up to opposed.
  # - with / cast: of the caucus's Yea and Nay votes on roll calls where it had
  #   a majority position, those cast with that majority (the basis of member
  #   pages' with_party_majority_pct).
  def self.party_row(kind, votes)
    opposed = agreed = 0
    matched = Hash.new(0)
    with = Hash.new(0)
    cast = Hash.new(0)
    votes.each do |v|
      maj = PARTY_KEYS.to_h do |p, key|
        yeas = v["#{key}_caucus_yeas"].to_i
        nays = v["#{key}_caucus_nays"].to_i
        m = caucus_majority(yeas, nays)
        if m
          with[p] += [yeas, nays].max
          cast[p] += yeas + nays
        end
        [p, m]
      end
      sides = caucus_sides(v)
      next unless sides

      if sides == "same"
        agreed += 1
      else
        opposed += 1
        won = v["carried"] ? "yes" : "no"
        matched[maj.key(won)] += 1
      end
    end
    { "key" => kind["key"], "label" => kind["label"], "roll_calls" => votes.size,
      "opposed" => opposed, "agreed" => agreed,
      "parties" => PARTY_KEYS.keys.map do |p|
        { "party" => p, "name" => "#{CAUCUS_NAMES[p]} caucus",
          "matched" => matched[p], "matched_pct" => share(matched[p], opposed),
          "with" => with[p], "cast" => cast[p], "with_pct" => share(with[p], cast[p]) }
      end }
  end

  # /votes/parties/: for the newest Congress with roll calls, by chamber, a row
  # for all its roll calls and one per kind of vote that has any (VOTE_KINDS
  # order). Nil with no votes, or before the export carries each caucus's Yeas
  # and Nays.
  def self.party_majorities(votes)
    return nil unless votes.any? { |v| v.key?("d_caucus_yeas") }

    congress = votes.map { |v| v["congress"].to_i }.max
    list = votes.select { |v| v["congress"].to_i == congress }
    chambers = CHAMBER_NAMES.filter_map do |chamber, name|
      cv = list.select { |v| v["chamber"] == chamber }
      next if cv.empty?

      by_kind = cv.group_by { |v| vote_kind(v.dig("procedure", "key")) }
      rows = [party_row({ "key" => "all", "label" => "All roll calls" }, cv)] +
             VOTE_KINDS.filter_map { |k| party_row(k, by_kind[k["key"]]) if by_kind[k["key"]] }
      { "chamber" => chamber, "name" => name, "rows" => rows }
    end
    dates = list.map { |v| v["vote_date"] }
    { "congress" => congress, "first_date" => dates.min, "last_date" => dates.max, "chambers" => chambers }
  end

  # Every roll call, newest first, in the short form /activity/
  # fetches (/activity/rollcalls.json) to list a clicked bar's roll calls:
  # week ("w", a Monday), chamber, policy area row ("a", nil before the export
  # carries policy_area) and kind to filter by, plus what each line shows.
  # activity.js writes these as text, never HTML.
  def self.activity_votes(votes)
    with_areas = votes.any? { |v| v.key?("policy_area") }
    votes.map do |v|
      question = [v["question"], (v["measure_label"] unless v["question"].to_s.include?(v["measure_label"].to_s))].compact.join(" · ")
      # The title line, as vote pages show it; with no title (a Speaker election),
      # the question is the title and isn't repeated above it ("q" nil).
      title = [v["measure_title"], v["vote_title"]].find { |t| !t.to_s.strip.empty? }
      { "u" => v["url"], "c" => v["chamber"], "w" => week_of(v).iso8601,
        "a" => with_areas ? policy_row(v) : nil, "k" => vote_kind(v.dig("procedure", "key")),
        "d" => Filters.ap_date(v["vote_date"]), "r" => v["roll_number"],
        "q" => title && question, "t" => title || question, "s" => v["result_label"] }
    end
  end

  # Rows on the policy area chart for votes that can't have a policy area,
  # listed after the areas themselves.
  NO_AREA = ["Nominations", "No bill recorded", "Not yet assigned"].freeze

  # A vote's row on the policy area chart: the CRS policy area of its bill;
  # nominations (PN numbers, including cloture on them) and votes that record
  # no bill have their own rows, as do bills CRS hasn't assigned an area yet.
  def self.policy_row(v)
    return v["measure_number"].to_s.start_with?("PN") ? "Nominations" : "No bill recorded" unless v["bill_type"]

    v["policy_area"].to_s.empty? ? "Not yet assigned" : v["policy_area"]
  end

  # Roll calls by policy area and chamber, stacked by kind of vote, for the
  # /activity/. Areas run from most roll calls in both chambers to
  # fewest; both chambers share one scale (width in percent of the largest
  # chamber's area). The NO_AREA rows have no subject to compare, so they're
  # counted ("other") rather than drawn, where a long Nominations row would
  # flatten every area; the table lists all rows. Nil until the export
  # carries policy_area, or when no vote has an area to draw.
  def self.policy_volume(votes)
    return nil unless votes.any? { |v| v.key?("policy_area") }

    counts = Hash.new { |h, k| h[k] = Hash.new(0) }
    votes.each { |v| counts[[policy_row(v), v["chamber"]]][vote_kind(v.dig("procedure", "key"))] += 1 }
    rows = counts.keys.map(&:first).uniq
    total = ->(row, chamber = nil) { counts.sum { |(r, c), k| r == row && (chamber.nil? || c == chamber) ? k.values.sum : 0 } }
    areas = (rows - NO_AREA).sort_by { |r| [-total.call(r), r] }
    return nil if areas.empty?

    other = NO_AREA & rows
    max = counts.reject { |(r, _), _| NO_AREA.include?(r) }.values.map { |k| k.values.sum }.max || 1
    present = CHAMBER_NAMES.select { |chamber, _| counts.keys.any? { |(_, c)| c == chamber } }

    drawn = counts.reject { |(r, _), _| NO_AREA.include?(r) }.values.flat_map(&:keys).uniq
    {
      # The legend: only kinds some area's bar has (nominations have no bill, so no area).
      "kinds" => VOTE_KINDS.select { |k| drawn.include?(k["key"]) }.map { |k| k.slice("key", "label") },
      "area_count" => areas.size,
      "other" => other.map do |row|
        { "area" => row, "counts" => present.filter_map { |c, name| "#{name} #{total.call(row, c)}" if total.call(row, c).positive? }.join(", ") }
      end,
      "chambers" => present.map do |chamber, name|
        { "chamber" => chamber, "name" => name, "rows" => areas.map do |row|
          c = counts.fetch([row, chamber], Hash.new(0))
          n = c.values.sum
          parts = VOTE_KINDS.filter_map { |k| "#{k["label"]} #{c[k["key"]]}" if c[k["key"]].positive? }
          { "area" => row, "total" => n, "pct" => (100.0 * n / max).round(2),
            "head" => "#{row} · #{name}", "kind_counts" => kind_counts(c),
            "segments" => VOTE_KINDS.filter_map do |k|
              { "kind" => k["key"], "pct" => (100.0 * c[k["key"]] / n).round(2) } if c[k["key"]].positive?
            end,
            "summary" => "#{row}, #{name}: " +
              (n.zero? ? "no roll calls" : "#{n} roll call#{"s" unless n == 1} · #{parts.join(" · ")}") }
        end }
      end,
      # The text version: one row per area, both chambers, then the NO_AREA rows.
      "table" => (areas + other).map { |row| { "area" => row, "house" => total.call(row, "house"), "senate" => total.call(row, "senate"), "total" => total.call(row) } }
    }
  end

  # ---- Home page modules ----
  # Each list holds its first rows from each chamber, so the chamber tabs
  # still fill it; the page shows HOME_ROWS[key] at a time (data-limit).
end
