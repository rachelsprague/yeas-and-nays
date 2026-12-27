# Part of _plugins/yan_data.rb (which loads every part): the bill page's lobbying section, from
# lobbying/{bill_id}.json. STYLE.md's lobbying rules apply: its own section on the measure's
# page, never beside a vote; no dollars; no sides; every report dated and linked; context by
# median only.
module Yan
  # A report's page on LDA.gov, which is all a filing link may be.
  LDA_FILING_URL = %r{\Ahttps://lda\.gov/filings/public/filing/[0-9a-f-]+/print/\z}

  QUARTER_NAMES = { 1 => "First", 2 => "Second", 3 => "Third", 4 => "Fourth" }.freeze

  def self.lda_url(url)
    url.is_a?(String) && url.match?(LDA_FILING_URL) ? url : nil
  end

  # LDA.gov's filing type in plain words: Q1 to Q4 a quarterly report, 1A to 4A an amendment,
  # 1T to 4T a termination report, 1@ to 4@ an amended termination report; a final Y marks a
  # report of no lobbying activity. nil for a code not in that form, so nothing is guessed.
  def self.lda_filing_type(code)
    m = code.is_a?(String) && code.match(/\A(?:Q[1-4]|[1-4]([AT@]))(Y)?\z/)
    return nil unless m

    label = { nil => "Quarterly report", "A" => "Amended report", "T" => "Termination report",
              "@" => "Amended termination report" }.fetch(m[1])
    m[2] ? "#{label}, no lobbying activity" : label
  end

  # The section's view from a measure's lobbying file, or nil when there's no file or no report in
  # it. Names are the filers' own words and are escaped by the template.
  def self.bill_lobbying(doc)
    return nil unless doc.is_a?(Hash) && doc["organization_count"].is_a?(Integer) && doc["filing_count"].is_a?(Integer)

    quarters = Array(doc["quarters"]).filter_map do |q|
      next unless q.is_a?(Hash) && q["year"].is_a?(Integer) && QUARTER_NAMES.key?(q["quarter"])

      filings = Array(q["filings"]).filter_map do |f|
        next unless f.is_a?(Hash)

        { "client" => text_or_nil(f["client_name"]), "registrant" => text_or_nil(f["registrant_name"]),
          "type" => lda_filing_type(f["filing_type"]), "posted" => iso_date(f["posted_date"]),
          "url" => lda_url(f["filing_url"]) }
      end
      next if filings.empty?

      { "name" => "#{QUARTER_NAMES[q["quarter"]]} quarter #{q["year"]}",
        "organizations" => q["organization_count"], "reports" => filings.size, "filings" => filings }
    end
    return nil if quarters.empty?

    median = doc["congress_median_organizations"]
    { "organizations" => doc["organization_count"], "reports" => doc["filing_count"],
      "first" => quarter_label(doc["first_quarter"]), "last" => quarter_label(doc["last_quarter"]),
      "congress" => doc["congress"], "measure_count" => doc["congress_measure_count"],
      "median" => median.is_a?(Numeric) ? median : nil, "quarters" => quarters }
  end

  def self.quarter_label(q)
    return nil unless q.is_a?(Hash) && q["year"].is_a?(Integer) && QUARTER_NAMES.key?(q["quarter"])

    "#{QUARTER_NAMES[q["quarter"]].downcase} quarter #{q["year"]}"
  end

  def self.text_or_nil(value)
    value.strip if value.is_a?(String) && !value.strip.empty?
  end
end
