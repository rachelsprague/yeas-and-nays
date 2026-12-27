# Part of _plugins/yan_data.rb (which loads every part): /trends/: roll calls by month.

module Yan
  # trends.json's margin ranges: roll calls by how many members would have had to
  # vote the other way to change the result, fewest first, with their labels.
  TREND_MARGINS = [["margin_1_votes", "1 member"], ["margin_2_5_votes", "2 to 5 members"],
                   ["margin_6_10_votes", "6 to 10 members"], ["margin_11_25_votes", "11 to 25 members"],
                   ["margin_over_25_votes", "More than 25 members"]].freeze

  TREND_COUNTS = (%w[roll_calls both_majorities_votes majorities_opposed_votes majorities_agreed_votes
                     member_positions not_voting_positions margin_votes] + TREND_MARGINS.map(&:first)).freeze

  # One band per margin range for a month's (or a chamber's total) counts: its
  # label, count, and share of the roll calls with a margin, to one decimal.
  def self.trend_margin_bands(counts)
    all = counts["margin_votes"]
    TREND_MARGINS.each_with_index.map do |(key, label), b|
      { "band" => b + 1, "label" => label, "count" => counts[key],
        "pct" => all.zero? ? 0.0 : (100.0 * counts[key] / all).round(1) }
    end
  end

  # The least room between two of a month chart's direct labels, in percent of
  # the plot's height (14% of the 120px plot is about 17px, a line of label text).
  TREND_LABEL_GAP = 14.0

  # Direct label positions for parts stacked bottom first, each part's height in
  # percent of a full-height column: each label at the middle of its part, in
  # percent from the bottom, then spread apart so no two are closer than
  # TREND_LABEL_GAP and none runs past the plot's top or bottom. The labels stay
  # in stacking order, and an empty part's label sits at the edge of its
  # neighbours.
  def self.trend_label_ys(heights)
    below = 0.0
    ys = heights.map do |h|
      mid = below + (h / 2.0)
      below += h
      mid
    end
    half = TREND_LABEL_GAP / 2
    ys.each_index { |i| ys[i] = [ys[i], i.zero? ? half : ys[i - 1] + TREND_LABEL_GAP].max }
    (ys.size - 1).downto(0) { |i| ys[i] = [ys[i], i == ys.size - 1 ? 100 - half : ys[i + 1] - TREND_LABEL_GAP].min }
    ys.map { |y| y.round(1) }
  end

  # The margin chart's direct labels, beside its last column: each range's label
  # at its band in the latest month with roll calls counted (trend_label_ys).
  # Bands are stacked fewest members first. [] when no month has roll calls
  # counted.
  def self.trend_margin_labels(rows)
    last = rows.reverse.find { |r| r["margin_votes"].positive? }
    return [] unless last

    last["margin_bands"].zip(trend_label_ys(last["margin_bands"].map { |b| b["pct"] })).map do |b, y|
      { "band" => b["band"], "label" => b["label"], "y" => y }
    end
  end

  # The party-majorities chart's direct labels, beside its last column: the
  # opposite-sides share (solid, "with", at the bottom) and the same-side share
  # (open, "against", on top), each at its part in the latest month with both
  # majorities (trend_label_ys). [] when no month has both majorities.
  def self.trend_majority_labels(rows)
    last = rows.reverse.find { |r| r["both_majorities_votes"].positive? }
    return [] unless last

    ys = trend_label_ys([last["opposed_pct"], last["agreed_pct"]])
    [{ "part" => "with", "label" => "Opposite sides", "y" => ys[0] },
     { "part" => "against", "label" => "Same side", "y" => ys[1] }]
  end

  # trends.json's months (the vote_trends_monthly mart), for /trends/; nil before
  # the first export. One series per chamber, House first: every month from its
  # first roll call to its last, months with none included, each month's counts
  # summed across Congresses (January of a new Congress can have the old one's
  # roll calls too). Party majorities: each column is full height, the opposite-
  # sides share solid and the same-side share an open box on top, so months compare
  # by share. Not Voting: each column's height is that month's share of member
  # positions, out of "top", the highest month of either chamber rounded up to a
  # whole percent, so both chambers' charts share one scale. Margins: each column
  # is full height, one band per range (fewest members at the bottom), each that
  # month's share of the roll calls with a margin. "margins" is false until the
  # export carries the margin counts, and the page then says so. A month with
  # nothing to show in a chart (majority_none, not_voting_none, margin_none) gets
  # a "none" mark in that chart's column instead of an unexplained gap.
  def self.trends(months)
    return nil if months.nil? || months.empty?

    zero = TREND_COUNTS.to_h { |k| [k, 0] }
    sums = months.group_by { |m| m["chamber"] }.transform_values do |rows|
      rows.group_by { |m| m["month"].to_s[0, 7] }.transform_values do |ms|
        TREND_COUNTS.to_h { |k| [k, ms.sum { |m| m[k].to_i }] }
      end
    end
    share = ->(c) { c["member_positions"].zero? ? nil : 100.0 * c["not_voting_positions"] / c["member_positions"] }
    top = [sums.slice(*CHAMBER_NAMES.keys).values.flat_map { |s| s.values.filter_map(&share) }.max.to_f.ceil, 1].max

    chambers = CHAMBER_NAMES.keys.filter_map do |chamber|
      next unless (s = sums[chamber])

      rows = month_span(s.keys).each_with_index.map do |ym, i|
        c = s.fetch(ym, zero)
        both = c["both_majorities_votes"]
        opposed_pct = both.zero? ? 0.0 : (100.0 * c["majorities_opposed_votes"] / both).round(1)
        # Either part keeps a sliver when it has any roll calls, so neither rounds away. The table
        # shows this value too: 1,999 of 2,000 reads 99.9%, not a 100.0% that hides the one.
        opposed_pct = opposed_pct.clamp(0.1, 99.9) if c["majorities_opposed_votes"].positive? && c["majorities_agreed_votes"].positive?
        nv = share.call(c)
        name = month_label(ym, i)["name"]
        majority_tip = if both.zero? then "#{name}: no roll calls with both majorities"
                       else "#{name}: #{with_commas(c["majorities_opposed_votes"])} on opposite sides, " \
                            "#{with_commas(c["majorities_agreed_votes"])} on the same side"
                       end
        not_voting_tip = if nv.nil? then "#{name}: no roll calls"
                         else "#{name}: #{with_commas(c["not_voting_positions"])} Not Voting of " \
                              "#{with_commas(c["member_positions"])} positions (#{nv.round(1)}%)"
                         end
        margin_bands = trend_margin_bands(c)
        margin_tip = if c["margin_votes"].zero? then "#{name}: no roll calls counted"
                     else "#{name}: " + margin_bands.map { |m| "#{with_commas(m["count"])} by #{m["label"].downcase}" }.join(", ")
                     end
        month_label(ym, i).merge(c).merge(
          "majority_tip" => majority_tip, "not_voting_tip" => not_voting_tip,
          "margin_bands" => margin_bands, "margin_tip" => margin_tip,
          "majority_none" => both.zero?, "not_voting_none" => nv.nil?, "margin_none" => c["margin_votes"].zero?,
          "opposed_pct" => opposed_pct, "agreed_pct" => both.zero? ? 0.0 : (100 - opposed_pct).round(1),
          "not_voting_pct" => nv&.round(1), "not_voting_height" => nv ? (100.0 * nv / top).round(1) : 0.0
        )
      end
      { "chamber" => chamber, "name" => CHAMBER_NAMES[chamber], "months" => rows,
        "first" => rows.first["name"], "last" => rows.last["name"],
        "totals" => (totals = TREND_COUNTS.to_h { |k| [k, rows.sum { |r| r[k] }] }),
        "margin_totals" => trend_margin_bands(totals), "margin_labels" => trend_margin_labels(rows),
        "majority_labels" => trend_majority_labels(rows) }
    end
    { "chambers" => chambers, "not_voting_top" => top, "margins" => months.any? { |m| m.key?("margin_votes") } }
  end
end
