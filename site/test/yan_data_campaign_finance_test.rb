# Tests for _plugins/yan_data.rb: member pages' campaign finance section (campaign_finance.rb).
# Run all with `make sitetest`.

require_relative "yan_data_helper"

class CampaignFinanceTest < Minitest::Test
  include SiteBuild

  HOUSE = { "bioguide_id" => "Z000001", "chamber" => "house", "state" => "KY" }.freeze

  def block(latest = {}, elections: nil)
    latest = {
      "election_year" => 2026, "period_start" => "2025-01-01", "coverage_start_date" => "2025-01-01",
      "coverage_end_date" => "2026-11-23", "last_report_type" => "POST-GENERAL",
      "receipts" => 1000.0, "disbursements" => 800.4, "cash_on_hand" => 1_234_567.5,
      "sources" => { "individual_unitemized_contributions" => 150.0, "individual_itemized_contributions" => 500.0,
                     "other_political_committee_contributions" => 200.0,
                     "political_party_committee_contributions" => 10.0, "candidate_contribution" => 0.0,
                     "loans_made_by_candidate" => nil, "other" => 140.0 },
      "individual_by_state" => { "in_state" => 300.0, "out_of_state" => 100.0, "through" => "2026-09-30" },
      "median" => { "receipts" => 900.0, "members" => 400, "counted" => true,
                    "sources" => { "individual_unitemized_contributions" => 100.0,
                                   "individual_itemized_contributions" => 600.0,
                                   "other_political_committee_contributions" => 250.0,
                                   "political_party_committee_contributions" => 5.0, "candidate_contribution" => 0.0,
                                   "loans_made_by_candidate" => nil, "other" => -20.0 } },
    }.merge(latest)
    { "candidate_id" => "H0KY00001", "latest" => latest,
      "elections" => elections || [{ "election_year" => 2026, "receipts" => 1000.0, "disbursements" => 800.4 },
                                   { "election_year" => 2024, "receipts" => 700.0, "disbursements" => nil }] }
  end

  def test_figures_are_whole_dollars_with_shares_of_receipts
    v = Yan.member_campaign_finance(block, HOUSE)
    assert_equal "$1,000", v["receipts"]
    assert_equal "$800", v["disbursements"]
    assert_equal "$1,234,568", v["cash_on_hand"]
    assert_equal "two-year", v["period"]
    assert_equal "Post-General", v["report_type"]
    unitemized = v["sources"].first
    assert_equal ["Individual contributions, unitemized ($200 or less)", "$150", 15.0],
                 unitemized.values_at("label", "amount", "pct")
    # Every FEC category is listed, a zero or unreported one too.
    assert_equal 7, v["sources"].size
    assert_nil v["sources"].find { |s| s["key"] == "loans_made_by_candidate" }["amount"]
    assert_in_delta 100.0, v["sources"].sum { |s| s["pct"] || 0 }, 0.2
    assert_equal 23.1, v["unitemized_share"]
    assert_equal({ "in_state" => "$300", "out_of_state" => "$100", "in_state_pct" => 75.0, "state" => "Kentucky",
                   "through" => "2026-09-30" }, v["by_state"])
  end

  def test_the_median_names_the_chamber_and_election_never_a_party
    assert_equal "House members who ran in the 2026 election", Yan.member_campaign_finance(block, HOUSE)["median"]["group"]
    senator = HOUSE.merge("chamber" => "senate")
    v = Yan.member_campaign_finance(block({ "election_year" => 2030 }), senator)
    assert_equal "senators who ran in the 2030 election", v["median"]["group"]
    assert_equal "six-year", v["period"]
    assert_nil Yan.member_campaign_finance(block({ "median" => nil }), HOUSE)["median"]
  end

  # Bars and median lines share one scale, the largest of any source or median (itemized's
  # median, 600, here). A negative median keeps its figure but gets no line.
  def test_each_source_gets_a_bar_and_a_median_on_one_scale
    v = Yan.member_campaign_finance(block, HOUSE)
    assert v["bars"]
    rows = v["sources"].to_h { |s| [s["key"], s.values_at("width", "median", "median_at")] }
    assert_equal({ "individual_unitemized_contributions" => [25.0, "$100", 16.7],
                   "individual_itemized_contributions" => [83.3, "$600", 100.0],
                   "other_political_committee_contributions" => [33.3, "$250", 41.7],
                   "political_party_committee_contributions" => [1.7, "$5", 0.8],
                   "candidate_contribution" => [0.0, "$0", 0.0],
                   "loans_made_by_candidate" => [0, nil, nil],
                   "other" => [23.3, "-$20", nil] }, rows)
  end

  def test_medians_without_bars_when_the_parts_do_not_add_up_or_there_are_no_receipts
    sources = block["latest"]["sources"].merge("other" => nil)
    refunds = block["latest"]["sources"].merge("candidate_contribution" => -50.0, "other" => 190.0)
    [block({ "sources" => sources }), block({ "receipts" => 0.0 }), block({ "sources" => refunds })].each do |b|
      v = Yan.member_campaign_finance(b, HOUSE)
      refute v["bars"]
      assert_equal [nil], v["sources"].map { |s| [s["width"], s["median_at"]] }.flatten.uniq
      assert_equal "$100", v["sources"].first["median"]
    end
  end

  def test_no_source_medians_from_an_older_file
    median = block["latest"]["median"].except("sources")
    v = Yan.member_campaign_finance(block({ "median" => median }), HOUSE)
    assert_equal [nil], v["sources"].map { |s| s["median"] }.uniq
    # The scale is then the largest source alone (itemized, 500).
    assert_equal 30.0, v["sources"].first["width"]
  end

  def test_history_is_every_earlier_election_linked_to_the_fec
    v = Yan.member_campaign_finance(block, HOUSE)
    assert_equal [{ "election_year" => 2024, "receipts" => "$700", "disbursements" => nil, "change" => nil,
                    "through" => nil,
                    "url" => "https://www.fec.gov/data/candidate/H0KY00001/?cycle=2024&election_full=true" }],
                 v["history"]
    assert_equal "https://www.fec.gov/data/candidate/H0KY00001/?cycle=2026&election_full=true", v["url"]
  end

  def election(year, receipts, through: "#{year}-12-31")
    { "election_year" => year, "coverage_start_date" => "#{year - 1}-01-01", "coverage_end_date" => through,
      "receipts" => receipts, "disbursements" => 1.0 }
  end

  def test_the_change_is_between_completed_periods_only
    elections = [election(2026, 500.0, through: "2026-11-23"), election(2024, 1500.0), election(2022, 1000.0),
                 election(2020, 1000.0), election(2018, 1250.0, through: "2018-11-26"), election(2016, 900.0)]
    history = Yan.member_campaign_finance(block({}, elections: elections), HOUSE)["history"]
    assert_equal [2024, 2022, 2020, 2018, 2016], history.map { |e| e["election_year"] }
    # The latest election (in progress) is above the table, not compared; 2020 is compared
    # with nothing because 2018's period isn't complete, and 2018 itself is dated instead.
    assert_equal ["+50.0%", "0.0%", nil, nil, nil], history.map { |e| e["change"] }
    assert_equal [nil, nil, nil, "2018-11-26", nil], history.map { |e| e["through"] }
  end

  def test_an_unfinished_earlier_period_is_dated_and_not_compared
    # A member whose latest election is the next one: the one before is still being reported.
    elections = [election(2028, 50.0, through: "2026-11-23"), election(2026, 800.0, through: "2026-11-23"),
                 election(2024, 1000.0)]
    v = Yan.member_campaign_finance(block({ "election_year" => 2028 }, elections: elections), HOUSE)
    assert_equal [[2026, nil, "2026-11-23"], [2024, nil, nil]],
                 v["history"].map { |e| e.values_at("election_year", "change", "through") }
  end

  def test_a_malformed_coverage_date_is_not_dated
    # "zzz" sorts after any date, but isn't one: neither complete nor dated.
    elections = [election(2026, 1.0, through: "2026-11-23"), election(2024, 750.0, through: "zzz"),
                 election(2022, 1000.0, through: nil), election(2020, 900.0)]
    history = Yan.member_campaign_finance(block({}, elections: elections), HOUSE)["history"]
    assert_equal [[nil, nil], [nil, nil], [nil, nil]], history.map { |e| e.values_at("change", "through") }
  end

  def test_a_decrease_is_signed_and_no_change_without_a_positive_base
    elections = [election(2026, 1.0, through: "2026-11-23"), election(2024, 750.0), election(2022, 1000.0),
                 election(2020, 0.0), election(2018, nil)]
    changes = Yan.member_campaign_finance(block({}, elections: elections), HOUSE)["history"].map { |e| e["change"] }
    assert_equal ["-25.0%", nil, nil, nil], changes
  end

  def test_the_member_page_shows_the_change_column
    elections = [election(2026, 500.0, through: "2026-11-23"), election(2024, 1500.0), election(2022, 1000.0)]
    elections << election(2020, 900.0, through: "2020-10-14")
    page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                      member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [],
                                                     "campaign_finance" => block({}, elections: elections) } })
           .fetch("/members/Z000001/index.html")
    table = page[%r{<h3 class="small">Earlier elections</h3>.*?</table>}m]
    assert_includes table, '<th scope="col">Change in receipts</th>'
    assert_includes table, "<td>$1,500</td><td>+50.0%</td>"
    assert_includes table, '2020</a> <span class="soft">(through Oct. 14, 2020)</span></td><td>$900</td><td>—</td>'
  end

  def test_a_malformed_candidate_id_gets_no_link
    assert_nil Yan.member_campaign_finance(block.merge("candidate_id" => "H0KY\"><x"), HOUSE)["url"]
  end

  def test_the_latest_report_is_dated_and_linked_only_to_the_fec
    v = Yan.member_campaign_finance(block({ "filed_date" => "2026-12-03",
                                            "filing_url" => "https://docquery.fec.gov/pdf/123/456.pdf" }), HOUSE)
    assert_equal "2026-12-03", v["filed"]
    assert_equal "https://docquery.fec.gov/pdf/123/456.pdf", v["filing_url"]
    ["https://example.com/x.pdf", "http://docquery.fec.gov/x.pdf", "https://fec.gov.example.com/x",
     "https://docquery.fec.gov/x\"><b>", "javascript:alert(1)"].each do |bad|
      assert_nil Yan.member_campaign_finance(block({ "filing_url" => bad }), HOUSE)["filing_url"], bad
    end
    assert_nil Yan.member_campaign_finance(block, HOUSE)["filed"]
  end

  def test_an_amended_filing_is_flagged_only_when_true
    assert Yan.member_campaign_finance(block({ "filed_date" => "2026-11-19", "filing_amended" => true }), HOUSE)["amended"]
    [false, nil, "true"].each do |v|
      refute Yan.member_campaign_finance(block({ "filed_date" => "2026-11-19", "filing_amended" => v }), HOUSE)["amended"], v.inspect
    end
  end

  def test_no_section_without_totals
    assert_nil Yan.member_campaign_finance(nil, HOUSE)
    assert_nil Yan.member_campaign_finance({ "latest" => nil }, HOUSE)
  end

  def test_the_member_page_shows_the_section_apart_from_votes
    filed = block({ "filed_date" => "2026-12-03", "filing_url" => "https://docquery.fec.gov/pdf/123/456.pdf" })
    files = { "Z000001" => { "sponsored" => [], "cosponsored" => [], "campaign_finance" => filed } }
    page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
           .fetch("/members/Z000001/index.html")
    section = page[%r{<section id="campaign-finance" aria-labelledby="money-h".*?</section>}m]
    refute_nil section
    # STYLE.md: every figure says when it was filed and links the FEC record.
    assert_includes section, 'through the <a class="link" href="https://docquery.fec.gov/pdf/123/456.pdf">' \
                             "Post-General report</a> filed Dec. 3, 2026, as published"
    assert_includes section, "Campaign finance: 2026 election"
    assert_includes section, 'href="/how/campaign-finance/"'
    assert_includes section, "Total receipts"
    assert_includes section, "<td><a class=\"link\" href=\"https://www.fec.gov/data/candidate/H0KY00001/?cycle=2024&amp;election_full=true\">2024</a></td>"
    # STYLE.md: money never shares a section with votes or tallies. It's a group of
    # its own, after the member's other groups (voting record, contact).
    refute_match(/roll calls?\b|\bYeas?\b|\bNays?\b/i, section)
    assert_includes section, %(<section id="campaign-finance" aria-labelledby="money-h" class="group facts money" data-pagefind-ignore>)
    # Each total says in a line what it counts.
    assert_equal 3, section.scan('<span class="def">').size
    assert_includes page, %(<li><a href="#campaign-finance">Campaign finance</a></li>)
    order = ['class="who"', 'id="part-record-h"', 'id="part-contact-h"', 'id="money-h"'].map { |s| page.index(s) }
    refute_includes order, nil
    assert_equal order.sort, order
    assert_equal page.rindex(/class="group[ "]/), page.index('class="group facts money"')
    no_money = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                          member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [] } })
               .fetch("/members/Z000001/index.html")
    refute_includes no_money, 'aria-labelledby="money-h"'
    # No matching report: the line names the report type, with no date or link.
    unfiled = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                         member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [], "campaign_finance" => block } })
              .fetch("/members/Z000001/index.html")
    assert_includes unfiled, "through the Post-General report, as published"
    # An amendment: the date is the amendment's, and the line says so.
    amended = block({ "filed_date" => "2026-12-10", "filing_amended" => true,
                      "filing_url" => "https://docquery.fec.gov/pdf/123/789.pdf" })
    amended_page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                              member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [], "campaign_finance" => amended } })
                   .fetch("/members/Z000001/index.html")
    assert_includes amended_page, "Post-General report</a>, amended Dec. 10, 2026, as published"
    refute_includes amended_page, "filed Dec. 10"
  end

  def source_rows(cf)
    page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                      member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [], "campaign_finance" => cf } })
           .fetch("/members/Z000001/index.html")
    page[%r{<h3 class="small">Receipts by source</h3>.*?</ul>}m]
  end

  # The note over the rows mentions median lines only when some are drawn, and names the
  # group for median figures shown without bars.
  def test_the_note_over_the_sources_says_only_what_is_drawn
    rows = source_rows(block)
    assert_includes rows, "The bars share one scale; each line marks the median for House members who ran in the 2026 election."
    # A line for each median of 0 or more (five); none for -$20 or a missing one.
    assert_equal 5, rows.scan('class="src-med"').size
    assert_includes rows, "Median: $600"
    # An older file, with no source medians: bars without lines, and the note says so.
    older = source_rows(block({ "median" => block["latest"]["median"].except("sources") }))
    assert_includes older, "The bars share one scale.</p>"
    refute_includes older, "each line marks"
    refute_includes older, "Median:"
    # No bars (the parts don't add up), medians still shown: the note names their group.
    unbarred = source_rows(block({ "sources" => block["latest"]["sources"].merge("other" => nil) }))
    assert_includes unbarred, "Each median is for House members who ran in the 2026 election."
    refute_includes unbarred, "src-track"
    assert_includes unbarred, "Median: $100"
  end
end
