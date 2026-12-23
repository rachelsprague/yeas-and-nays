# Tests for _plugins/yan_data.rb: urls. Run all with `make sitetest`.

require_relative "yan_data_helper"

# Links from the data reach a page only as http(s) web addresses.
class WebUrlTest < Minitest::Test
  include SiteBuild

  def test_only_http_and_https_pass
    %w[https://www.house.gov/ http://example.senate.gov HTTPS://X.COM/a].each { |u| assert_equal u, Yan.web_url(u) }
    ["javascript:alert(1)", "JavaScript:alert(1)", " javascript:alert(1)", "data:text/html,x", "//example.com/",
     "/members/", "www.house.gov", "https:example.com", "", nil, 7].each { |u| assert_nil Yan.web_url(u), u.inspect }
  end

  def test_text_url_ends_the_path_ahead_of_a_query_or_fragment
    base = "https://www.congress.gov/bill/119th-congress/house-bill/1"
    assert_equal "#{base}/text", Yan.text_url(base)
    assert_equal "#{base}/text", Yan.text_url("#{base}/")
    assert_equal "#{base}/text?s=1&r=2", Yan.text_url("#{base}?s=1&r=2")
    assert_equal "#{base}/text#top", Yan.text_url("#{base}/#top")
    assert_equal "#{base}/text?a=b/c#d?e", Yan.text_url("#{base}?a=b/c#d?e")
    assert_nil Yan.text_url(nil)
  end

  # Every link field holds a script URL; none reaches a page, and the page
  # leaves out each link it dropped (an http:// one stays).
  def test_other_schemes_are_dropped_from_every_page
    bad = "javascript:alert(1)"
    member = EscapingTest::MEMBER.merge("website_url" => bad, "contact_form_url" => "JavaScript:alert(1)",
                                        "x_url" => " javascript:alert(1)", "facebook_url" => "data:text/html,alert(1)",
                                        "mastodon_url" => "http://example.social/@ex")
    vote = EscapingTest::VOTE.merge("congress_gov_url" => bad, "source_url" => bad)
    bill = MemberCosponsoredTest::BILL.merge("congress_gov_url" => bad)
    item = { "chamber" => "house", "item_id" => "a", "week_date" => "2026-11-09", "question" => nil,
             "category" => "Items that may be considered under suspension of the rules", "measure_number" => "H.R. 1",
             "bill_type" => "hr", "measure_label" => "H.R. 1", "title" => "Linked Act", "amends" => nil,
             "congress_gov_url" => bad, "vote_id" => nil }
    built = build_site([member], [[vote, EscapingTest::DOC]], time: "2026-11-13 12:00:00 -0500",
                       member_files: { "Z000001" => { "sponsored" => [bill], "cosponsored" => [bill] } },
                       schedule: { "items" => [item] })

    built.each { |path, html| refute_match(/alert|data:text/, html, path) }
    member_page = built.fetch("/members/Z000001/index.html")
    assert_includes member_page, '<a href="http://example.social/@ex"'
    refute_includes member_page, "Website ("
    refute_includes member_page, "Contact form"
    refute_includes member_page, 'title="X"'
    # Each bill's title as text, in both lists and the Activity row for introducing it
    # (no cosponsored date, so no row for that), with no link to the page itself.
    assert_equal 3, member_page.scan('<span class="t">A bill to rename a post office</span>').size
    refute_includes member_page, 'href=""'
    vote_page = built.fetch("/votes/119/house/1/1/index.html")
    # The bill's summary section stays, without its Congress.gov link.
    assert_includes vote_page, "No Congressional Research Service summary of"
    refute_includes vote_page, "Full text on Congress.gov"
    refute_includes vote_page, "Official sources"
    refute_includes vote_page, 'href=""'
    assert_includes built.fetch("/schedule/index.html"), "Linked Act"
  end
end

# A vote's page path takes only integer fields and a known chamber.
class VoteUrlTest < Minitest::Test
  VOTE = { "vote_id" => "h119-1-0001", "congress" => 119, "chamber" => "house", "session" => 1, "roll_number" => 1 }.freeze

  def test_a_vote_url_from_its_fields
    assert_equal "/votes/119/house/1/1/", Yan.vote_url(VOTE)
    assert_equal "/votes/119/senate/2/334/", Yan.vote_url(VOTE.merge("chamber" => "senate", "session" => 2, "roll_number" => 334))
  end

  # The bot's vote_page_url is checked against the same cases (tests/test_bot.py),
  # so its posts link the paths this builds.
  def test_the_paths_the_bot_links
    cases = JSON.parse(File.read(File.expand_path("../../tests/fixtures/vote_urls.json", __dir__)))
    refute_empty cases
    cases.each { |c| assert_equal c["path"], Yan.vote_url(c["vote"]) }
  end

  def test_other_values_stop_the_build
    [["roll_number", "1/../../x"], ["roll_number", "1"], ["roll_number", 0], ["roll_number", nil],
     ["session", 1.5], ["congress", -119], ["chamber", "joint"], ["chamber", nil]].each do |field, value|
      error = assert_raises(ArgumentError, "#{field}: #{value.inspect}") { Yan.vote_url(VOTE.merge(field => value)) }
      assert_includes error.message, '"h119-1-0001"'
    end
  end
end
