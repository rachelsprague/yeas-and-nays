# Tests for _plugins/yan_data.rb: bill pages' lobbying section (lobbying.rb).
# Run all with `make sitetest`.

require_relative "yan_data_helper"

class LobbyingTest < Minitest::Test
  include SiteBuild

  URL = "https://lda.gov/filings/public/filing/4ccd5864-1737-4586-9c83-8a0000110319/print/"

  def filing(client, registrant, extra = {})
    { "client_name" => client, "registrant_name" => registrant, "filing_type" => "Q2",
      "posted_date" => "2025-07-21", "filing_url" => URL }.merge(extra)
  end

  def doc(extra = {})
    { "bill_id" => "119-hr-1", "congress" => 119, "organization_count" => 2, "filing_count" => 3,
      "first_quarter" => { "year" => 2025, "quarter" => 1 }, "last_quarter" => { "year" => 2025, "quarter" => 2 },
      "congress_measure_count" => 240, "congress_median_organizations" => 3,
      "quarters" => [
        { "year" => 2025, "quarter" => 2, "organization_count" => 2, "filing_count" => 2,
          "filings" => [filing("ACME", "Firm A"), filing("Beta Co", "Firm B", "filing_type" => "2A")] },
        { "year" => 2025, "quarter" => 1, "organization_count" => 1, "filing_count" => 1,
          "filings" => [filing("ACME", "ACME", "filing_type" => "Q1")] },
      ] }.merge(extra)
  end

  def page_for(lobbying, vote_extra = {})
    v = EscapingTest::VOTE.merge("measure_label" => "H.R. 1", "bill_number" => "1").merge(vote_extra)
    built = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]], lobbying_files: lobbying)
    without_footer(built.fetch("/bills/119/hr-1/index.html"))
  end

  def test_filing_types_are_put_in_plain_words
    { "Q1" => "Quarterly report", "Q4" => "Quarterly report", "2A" => "Amended report", "1T" => "Termination report",
      "3@" => "Amended termination report", "Q2Y" => "Quarterly report, no lobbying activity" }.each do |code, label|
      assert_equal label, Yan.lda_filing_type(code), code
    end
    ["Q5", "5A", "", "X", nil, 2, "Q2<b>"].each { |bad| assert_nil Yan.lda_filing_type(bad), bad.inspect }
  end

  def test_only_lda_report_pages_are_linked
    ["javascript:alert(1)", "http://lda.gov/filings/public/filing/abc/print/", "https://example.com/x",
     "https://lda.gov/filings/public/filing/abc/print/?x=1", "https://lda.gov.evil.test/filings/public/filing/a/print/", nil].each do |bad|
      assert_nil Yan.lda_url(bad), bad.inspect
    end
    assert_equal URL, Yan.lda_url(URL)
  end

  def test_view_is_nil_without_a_file_or_a_report
    assert_nil Yan.bill_lobbying(nil)
    assert_nil Yan.bill_lobbying({})
    assert_nil Yan.bill_lobbying(doc("quarters" => []))
    assert_nil Yan.bill_lobbying(doc("quarters" => [{ "year" => 2025, "quarter" => 9, "filings" => [filing("A", "B")] }]))
    # A quarter with nothing usable in it is dropped, and a file without its counts is no section
    # (never a false "0 organizations").
    assert_nil Yan.bill_lobbying(doc("quarters" => [{ "year" => 2025, "quarter" => 2, "filings" => ["x", nil, 3] }]))
    assert_nil Yan.bill_lobbying(doc("organization_count" => nil))
    assert_nil Yan.bill_lobbying(doc("filing_count" => "3"))
  end

  def test_no_median_sentence_without_a_number
    ["3", nil].each do |bad|
      section = page_for("119-hr-1" => doc("congress_median_organizations" => bad))[%r{<section class="section" aria-labelledby="lobbying-h".*?</section>}m]
      refute_includes section, "the median is"
    end
  end

  def test_page_lists_every_report_by_quarter_with_links_and_no_amounts
    page = page_for("119-hr-1" => doc)
    section = page[%r{<section class="section" aria-labelledby="lobbying-h".*?</section>}m]
    refute_nil section
    assert_includes section, %(<h2 id="lobbying-h" class="section-h sm">Lobbying reports that name H.R. 1</h2>)
    assert_includes section, 'href="/how/lobbying/"'
    assert_includes section, "2 organizations filed 3 lobbying reports under the Lobbying Disclosure Act that name H.R. 1, " \
                             "from the first quarter 2025 to the second quarter 2025."
    assert_includes section, "the median is 3 organizations."
    assert_includes section, "Second quarter 2025: 2 organizations, 2 reports"
    assert_includes section, "First quarter 2025: 1 organization, 1 report"
    assert_includes section, %(<a class="link" href="#{URL}">Report</a>)
    assert_includes section, "Amended report, posted July 21, 2025"
    assert_operator section.index("Second quarter"), :<, section.index("First quarter")
    assert_operator section.index("ACME"), :<, section.index("Beta Co")
    # STYLE.md: no dollars, no sides, and nothing about votes or tallies.
    refute_match(/\$\d|supports?\b|opposes?\b|\bYeas?\b|\bNays?\b/, section)
    assert_includes section, "so no amounts are shown here"
    # It is a section of its own, not part of the roll call table, and never on the vote's page.
    assert_operator page.index('id="lobbying-h"'), :>, page.index('id="summary-h"')
  end

  def test_no_section_without_a_file
    refute_includes page_for({}), "lobbying-h"
  end

  def test_filer_names_are_escaped_and_bad_links_are_dropped
    hostile = %q(<script>alert("x")</script> & "Co")
    d = doc("quarters" => [{ "year" => 2025, "quarter" => 2, "organization_count" => 1, "filing_count" => 1,
                             "filings" => [filing(hostile, %q(<img src=x onerror=y>), "filing_url" => "javascript:alert(1)",
                                                  "filing_type" => "<b>")] }])
    page = page_for("119-hr-1" => d)
    section = page[%r{<section class="section" aria-labelledby="lobbying-h".*?</section>}m]
    refute_includes section, "<script>"
    refute_includes section, "<img"
    refute_includes section, "javascript:"
    refute_includes section, "<b>"
    assert_includes section, "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &quot;Co&quot;"
    assert_includes section, "&lt;img src=x onerror=y&gt;"
    refute_includes section, ">Report</a>"
  end

  def test_missing_names_and_dates_are_said_plainly
    d = doc("quarters" => [{ "year" => 2025, "quarter" => 2, "organization_count" => 1, "filing_count" => 1,
                             "filings" => [filing(nil, " ", "posted_date" => nil)] }])
    section = page_for("119-hr-1" => d)[%r{<section class="section" aria-labelledby="lobbying-h".*?</section>}m]
    assert_includes section, "Client not named"
    assert_includes section, "registrant not named"
    refute_includes section, "posted "
  end

  def test_money_never_appears_on_vote_pages
    v = EscapingTest::VOTE.merge("measure_label" => "H.R. 1", "bill_number" => "1")
    built = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]], lobbying_files: { "119-hr-1" => doc })
    built.each do |path, html|
      next if path.start_with?("/bills/") || path.start_with?("/how/lobbying/") || path.start_with?("/data/")

      refute_includes html, "lobbying-h", path
    end
  end
end
