# Part of _plugins/yan_data.rb (which loads every part): the member page's campaign finance
# section, from members/{id}.json campaign_finance. STYLE.md's campaign finance rules apply:
# its own section, FEC labels, every figure dated and linked, context by median only.
module Yan
  # Receipts by source, in the order the page lists them, with the FEC's labels.
  RECEIPT_SOURCES = [
    ["individual_unitemized_contributions", "Individual contributions, unitemized ($200 or less)"],
    ["individual_itemized_contributions", "Individual contributions, itemized (over $200)"],
    ["other_political_committee_contributions", "Other committee contributions (such as PACs)"],
    ["political_party_committee_contributions", "Party committee contributions"],
    ["candidate_contribution", "Candidate contributions"],
    ["loans_made_by_candidate", "Candidate loans"],
    ["other", "Transfers, other loans and other receipts"],
  ].freeze

  def self.dollars(amount)
    return nil if amount.nil?

    n = amount.to_f.round
    "#{"-" if n.negative?}$#{with_commas(n.abs)}"
  end

  def self.share(part, whole)
    return nil unless part && whole && whole.to_f.positive?

    (100.0 * part.to_f / whole.to_f).round(1)
  end

  # The section's view, or nil when the member has no saved FEC totals.
  def self.member_campaign_finance(cf, member)
    return nil unless cf && cf["latest"]

    latest = cf["latest"]
    receipts = latest["receipts"]
    year = latest["election_year"]
    senate = member["chamber"] == "senate"
    medians = latest.dig("median", "sources") || {}
    # The bars need every part: with `other` null the parts don't add up to receipts, and a
    # negative part (refunds over contributions) can't be drawn. A median can be negative
    # too (a chamber's refunds): its marker is then left off, but its figure stays.
    drawable = receipts.to_f.positive? && !latest.dig("sources", "other").nil? &&
               latest["sources"].values.none? { |v| v.to_f.negative? }
    # One scale for every bar and median marker, so rows compare with each other.
    scale = RECEIPT_SOURCES.flat_map { |key, _| [latest.dig("sources", key), medians[key]] }.map(&:to_f).max
    sources = RECEIPT_SOURCES.map do |key, label|
      amount = latest.dig("sources", key)
      median = medians[key]
      { "key" => key, "label" => label, "amount" => dollars(amount), "pct" => share(amount, receipts),
        "width" => drawable ? share(amount, scale) || 0 : nil,
        "median" => dollars(median),
        "median_at" => drawable && median.to_f >= 0 ? share(median, scale) : nil }
    end
    individual = %w[individual_unitemized_contributions individual_itemized_contributions]
                 .map { |k| latest.dig("sources", k).to_f }.sum
    {
      "election_year" => year,
      "period" => senate ? "six-year" : "two-year",
      "period_start" => latest["period_start"],
      "coverage_start" => latest["coverage_start_date"],
      "coverage_end" => latest["coverage_end_date"],
      # The FEC's report type in title case: "OCTOBER QUARTERLY" -> "October Quarterly".
      "report_type" => latest["last_report_type"]&.gsub(/[A-Za-z]+/, &:capitalize),
      # When that report was filed, and a link to it; nil when no report matched the totals.
      "filed" => latest["filed_date"],
      # True when the filing is an amendment: "filed" is then the amendment's date.
      "amended" => latest["filing_amended"] == true,
      "filing_url" => fec_url(latest["filing_url"]),
      "receipts" => dollars(receipts),
      "disbursements" => dollars(latest["disbursements"]),
      "cash_on_hand" => dollars(latest["cash_on_hand"]),
      "sources" => sources,
      "bars" => drawable,
      # Whether any row has a median line, and whether any has a median figure: the note
      # above the rows mentions only what's there.
      "median_lines" => sources.any? { |s| s["median_at"] },
      "source_medians" => sources.any? { |s| s["median"] },
      "unitemized_share" => individual.positive? ? share(latest.dig("sources", "individual_unitemized_contributions"), individual) : nil,
      "by_state" => member_by_state(latest["individual_by_state"], member),
      "median" => member_median(latest["median"], member, year),
      "history" => member_history(cf, year),
      "url" => fec_candidate_url(cf["candidate_id"], year),
    }
  end

  # Earlier elections, newest first, each with the change in receipts from the one before it
  # in the member's own list. The change is only between two completed periods: a period
  # still being reported looks low next to a finished one, so it gets no change and is
  # dated instead ("through").
  def self.member_history(cf, year)
    elections = (cf["elections"] || []).sort_by { |e| -e["election_year"].to_i }
    elections.each_with_index.filter_map do |e, i|
      next if e["election_year"] == year

      previous = elections[i + 1]
      done = period_complete?(e)
      { "election_year" => e["election_year"], "receipts" => dollars(e["receipts"]),
        "disbursements" => dollars(e["disbursements"]),
        "change" => done && previous && period_complete?(previous) ? change_pct(e["receipts"], previous["receipts"]) : nil,
        # Only a real date, so a malformed one shows no date rather than failing ap_date.
        "through" => done || iso_date(e["coverage_end_date"]).nil? ? nil : e["coverage_end_date"],
        "url" => fec_candidate_url(cf["candidate_id"], e["election_year"]) }
    end
  end

  # Whether the FEC's totals cover the whole two-year period, through Dec. 31 of the
  # election year.
  def self.period_complete?(election)
    end_date = iso_date(election["coverage_end_date"]) # bills.rb: a Date, or nil if malformed
    !end_date.nil? && election["election_year"].is_a?(Integer) && end_date >= Date.new(election["election_year"], 12, 31)
  end

  # The percent change from `before` to `now`, signed, to one decimal ("+12.5%", "-3.0%");
  # nil without both figures or when `before` isn't positive.
  def self.change_pct(now, before)
    return nil unless now && before && before.to_f.positive?

    pct = (100.0 * (now.to_f - before.to_f) / before.to_f).round(1)
    pct = 0.0 if pct.zero? # not "-0.0%"
    "#{pct.positive? ? "+" : ""}#{format("%.1f", pct)}%"
  end

  def self.member_by_state(by_state, member)
    return nil unless by_state

    total = by_state["in_state"].to_f + by_state["out_of_state"].to_f
    return nil unless total.positive?

    { "in_state" => dollars(by_state["in_state"]), "out_of_state" => dollars(by_state["out_of_state"]),
      "in_state_pct" => share(by_state["in_state"], total), "state" => STATE_NAMES.fetch(member["state"], member["state"]),
      "through" => by_state["through"] }
  end

  def self.member_median(median, member, year)
    return nil unless median

    # Members on the site who ran in that election, not every candidate in it.
    chamber = member["chamber"] == "senate" ? "senators who ran in the #{year} election" : "House members who ran in the #{year} election"
    { "receipts" => dollars(median["receipts"]), "members" => median["members"], "group" => chamber,
      "counted" => median["counted"] }
  end

  FEC_URL = %r{\Ahttps://(?:[a-z0-9-]+\.)*fec\.gov/[^\s"'<>]*\z}

  # A link to the FEC's own site, or nil: it goes into an href.
  def self.fec_url(url)
    url.is_a?(String) && url.match?(FEC_URL) ? url : nil
  end

  FEC_CANDIDATE_ID = /\A[HSP][0-9][A-Z0-9]{7}\z/

  # The FEC's page for the candidate's totals in one election; nil for an ID not in the FEC's form.
  def self.fec_candidate_url(candidate_id, year)
    return nil unless candidate_id.is_a?(String) && candidate_id.match?(FEC_CANDIDATE_ID) && year.is_a?(Integer)

    "https://www.fec.gov/data/candidate/#{candidate_id}/?cycle=#{year}&election_full=true"
  end
end
