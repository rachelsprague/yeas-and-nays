# Part of _plugins/yan_data.rb (which loads every part): chamber medians and report cards.

module Yan
  # The median of a list of numbers, to one decimal; nil for none.
  def self.median(xs)
    return nil if xs.empty?

    s = xs.sort
    mid = s.size / 2
    (s.size.odd? ? s[mid] : (s[mid - 1] + s[mid]) / 2.0).round(1)
  end

  # Per chamber, the members its medians count: those with roll calls in the given
  # Congress (their last), and at least a tenth as many as the member with the most,
  # so a few roll calls don't weigh the same as a full term. A share, not a fixed
  # number, so medians show from a Congress's first roll call.
  def self.median_members(members, congress)
    in_congress = members.select { |m| m["roll_calls"].to_i.positive? && m["last_congress"].to_i == congress.to_i }
    CHAMBER_NAMES.to_h do |chamber, _|
      ms = in_congress.select { |m| m["chamber"] == chamber }
      most = ms.map { |m| m["roll_calls"].to_i }.max
      [chamber, ms.select { |m| m["roll_calls"].to_i * 10 >= most }]
    end
  end

  # Per chamber, the median missed-votes and with-party-majority rates of its
  # median_members, so a profile can show one beside the member's own.
  def self.chamber_medians(members, congress)
    counted = median_members(members, congress)
    CHAMBER_NAMES.to_h do |chamber, name|
      ms = counted[chamber]
      [chamber, { "name" => name, "members" => ms.size,
                  "missed_votes_pct" => median(ms.map { |m| m["missed_votes_pct"].to_f }),
                  "with_party_majority_pct" => median(ms.filter_map { |m| m["with_party_majority_pct"]&.to_f }) }]
    end
  end

  # The counts /members/report-cards/ shows, in order. Each is ranked highest first.
  REPORT_CARD_MEASURES = [
    { "key" => "missed_votes_pct", "label" => "Votes missed", "pct" => true },
    { "key" => "with_party_majority_pct", "label" => "With party majority", "pct" => true },
    { "key" => "bills_sponsored", "label" => "Bills introduced" },
    { "key" => "bills_past_committee", "label" => "Past committee" },
    { "key" => "bills_passed_one_chamber", "label" => "Passed a chamber" },
    { "key" => "bills_became_law", "label" => "Became law" },
    { "key" => "cross_party_cosponsors_pct", "label" => "Cosponsors from another party", "pct" => true },
  ].freeze

  # Per chamber, a report card row for each member with roll calls in the given
  # Congress (their last), and each measure's rank within the chamber, highest
  # first. Only median_members are ranked, so a member who served a few weeks isn't
  # compared with full terms; the others are listed with their counts and no rank.
  # A tie shares the rank (two at 3rd, then 5th). A member with no value for a
  # measure (no sponsored list yet, or no cosponsors) has no rank in it.
  def self.report_cards(members, congress)
    counted = median_members(members, congress)
    CHAMBER_NAMES.to_h do |chamber, name|
      ranked = counted[chamber]
      ranked_ids = ranked.to_h { |m| [m["bioguide_id"], true] }
      values = REPORT_CARD_MEASURES.to_h do |measure|
        [measure["key"], ranked.filter_map { |m| m[measure["key"]] }.map(&:to_f)]
      end
      listed = members.select do |m|
        m["chamber"] == chamber && m["roll_calls"].to_i.positive? && m["last_congress"].to_i == congress.to_i
      end
      rows = listed.map do |m|
        is_ranked = ranked_ids.key?(m["bioguide_id"])
        cells = REPORT_CARD_MEASURES.map do |measure|
          value = m[measure["key"]]
          cell = { "value" => value }
          if is_ranked && !value.nil?
            vs = values[measure["key"]]
            cell["rank"] = 1 + vs.count { |x| x > value.to_f }
            cell["tied"] = vs.count(value.to_f) > 1
          end
          cell
        end
        { "member" => m, "ranked" => is_ranked, "cells" => cells }
      end
      [chamber, { "name" => name, "rows" => rows,
                  "out_of" => REPORT_CARD_MEASURES.map { |measure| values[measure["key"]].size },
                  "unranked" => rows.count { |r| !r["ranked"] } }]
    end
  end

  # One member's report card for their own page: their row of a chamber's
  # report_cards, with each measure's label and the number ranked in it, so the
  # page shows the same counts and ranks as /members/report-cards/.
  def self.member_report_card(card, row)
    items = REPORT_CARD_MEASURES.each_with_index.map do |measure, i|
      measure.slice("label", "pct").merge(row["cells"][i], "out_of" => card["out_of"][i])
    end
    { "chamber_name" => card["name"], "ranked" => row["ranked"], "items" => items }
  end
end
