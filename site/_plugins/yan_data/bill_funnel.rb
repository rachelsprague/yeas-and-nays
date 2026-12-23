# Part of _plugins/yan_data.rb (which loads every part): /bills/: how far each Congress's measures got.

module Yan
  # The steps of the bill funnel, in order, and the measure groups, each with the last
  # step it can reach (bill_funnel mart): only bills and joint resolutions go to the
  # President; a simple resolution goes through one chamber.
  FUNNEL_STEPS = [
    ["introduced", "Introduced"], ["past_committee", "Past committee"],
    ["passed_one_chamber", "Passed one chamber"], ["passed_both_chambers", "Passed both chambers"],
    ["became_law", "Became law"]
  ].freeze
  FUNNEL_GROUPS = [
    ["bills", "Bills and joint resolutions", 5],
    ["concurrent_resolutions", "Concurrent resolutions", 4],
    ["simple_resolutions", "Simple resolutions", 3]
  ].freeze

  # bill_funnel.json for /bills/: nil before the first download (no stages). "lead" is the
  # newest Congress's bills and joint resolutions, one bar per step, each with its share of
  # those introduced ("width" is that share, at least 0.5 when nonzero so a bar shows).
  # "groups" has a table per measure group: each Congress, newest first, with its counts at
  # the same point in its term as the newest Congress ("at_point") and, for a finished
  # Congress, in its whole term ("whole"; nil for the newest, whose counts are the same).
  def self.bill_funnel(doc)
    stages = (doc || {})["stages"] || []
    return nil if stages.empty?

    newest = doc["newest_congress"]
    by_key = stages.to_h { |s| [[s["congress"], s["measure_group"], s["stage"]], s] }
    congresses = stages.map { |s| s["congress"] }.uniq.sort.reverse
    groups = FUNNEL_GROUPS.map do |key, label, last|
      steps = FUNNEL_STEPS.first(last)
      rows = congresses.map do |c|
        found = steps.map { |step, _| by_key[[c, key, step]] }
        next if found.all?(&:nil?)

        at_point = found.map { |s| s ? s["measures_at_same_point"] : 0 }
        whole = found.map { |s| s ? s["measures"] : 0 }
        { "congress" => c, "is_newest" => c == newest,
          "same_point_date" => found.compact.first["same_point_date"],
          "at_point" => funnel_cells(at_point), "whole" => c == newest ? nil : funnel_cells(whole) }
      end.compact
      { "key" => key, "label" => label, "steps" => steps.map(&:last), "congresses" => rows }
    end
    lead_row = groups.first["congresses"].find { |r| r["is_newest"] }
    lead = lead_row && FUNNEL_STEPS.each_with_index.map do |(_, label), i|
      cell = lead_row["at_point"][i]
      share = cell["share"] || 100.0
      { "label" => label, "count" => cell["count_label"], "share" => cell["share_label"],
        "width" => cell["count"].positive? ? [share, 0.5].max.round(2) : 0 }
    end
    { "newest_congress" => newest, "as_of_date" => doc["as_of_date"], "days_into_term" => doc["days_into_term"],
      "lead" => lead, "groups" => groups }
  end

  # Counts for one Congress and group, each after the first with its share of those
  # introduced (one decimal; nil when none were introduced).
  def self.funnel_cells(counts)
    introduced = counts.first
    counts.each_with_index.map do |n, i|
      share = i.positive? && introduced.positive? ? n * 100.0 / introduced : nil
      { "count" => n, "count_label" => with_commas(n), "share" => share,
        "share_label" => share && format("%.1f%%", share) }
    end
  end
end
