# Tests for _plugins/yan_data.rb: bills. Run all with `make sitetest`.

require_relative "yan_data_helper"

# A page per bill or resolution with a roll call (Yan.bill_page).
class BillPagesTest < Minitest::Test
  include SiteBuild

  PATH = { "track" => "law", "steps" => [
    { "key" => "introduced", "label" => "Introduced", "status" => "done", "date" => "2025-01-02", "anchor" => "introduced",
      "current" => false },
    { "key" => "passed_house", "label" => "Passed House", "status" => "upcoming", "anchor" => "first-chamber",
      "current" => true }
  ] }.freeze

  def test_url_only_for_a_bill_with_a_safe_type_and_number
    v = { "congress" => 119, "bill_type" => "hjres", "bill_number" => "42" }
    assert_equal "/bills/119/hjres-42/", Yan.bill_url(v)
    assert_nil Yan.bill_url(v.merge("bill_type" => nil, "bill_number" => nil, "measure_number" => "PN5"))
    assert_nil Yan.bill_url(v.merge("bill_type" => "hr/../x"))
    assert_nil Yan.bill_url(v.merge("bill_number" => "0"))
    assert_nil Yan.bill_url(v.merge("bill_number" => "4a"))
    assert_nil Yan.bill_url(v.merge("congress" => "119"))
  end

  # A long official title is cut at a word boundary with an ellipsis; short ones are untouched.
  def test_clip_cuts_at_a_word_boundary
    assert_equal "H.R. 1", Yan.clip("H.R. 1", 60)
    assert_equal "A bill to amend the Act…", Yan.clip("A bill to amend the Act, and for other purposes", 35)
    assert_equal "Expanding access to care…", Yan.clip("Expanding access to care for the aged", 33), "trailing small words are dropped"
    assert_equal "To…", Yan.clip("To the", 4), "a cut of nothing but small words is kept"
    assert_equal "Expanding care…", Yan.clip("Expanding care for THE aged", 25), "small words match in any case and in a chain"
    assert_equal "Act…", Yan.clip("Act of the, other things here", 14), "punctuation before a small word is trimmed too"
    assert_equal "Act…", Yan.clip("Act — the other thing here", 13), "a dash left at the cut is trimmed"
    assert_equal "Medicare-for…", Yan.clip("Medicare-for-All Act long", 14), "a small word inside a hyphenated compound stays"
    assert_equal "Supercalifragilistic…", Yan.clip("Supercalifragilisticexpialidocious", 21)
    assert_operator Yan.clip("word " * 100, 60).length, :<=, 60
    assert_equal "a" * 60, Yan.clip("a" * 60, 60), "text exactly at the limit is kept whole"
    assert_equal "é" * 9 + "…", Yan.clip("é" * 30, 10), "multibyte text is cut by character"
  end

  def test_long_bill_title_is_shortened_in_the_page_title_and_card_but_not_the_heading
    long = "A bill to provide for #{"the orderly review of many things " * 14}"
    page = Yan::BillPage.new(Jekyll::Site.new(Jekyll.configuration("source" => SOURCE, "quiet" => true)),
                             "url" => "/bills/119/hr-1/", "label" => "H.R. 1", "title" => long)
    assert_operator page.data["title"].length, :<=, Yan::BILL_TITLE_MAX
    assert_operator page.data["og_title"].length, :<=, Yan::BILL_TITLE_MAX
    assert page.data["title"].start_with?("H.R. 1: A bill to provide"), page.data["title"]
    assert page.data["title"].end_with?("…")
    assert_equal long, page.data["bill"]["title"]
  end

  # Title and latest action come from the newest roll call that has one; rows run oldest first.
  def test_page_takes_the_latest_roll_call_and_lists_them_all
    base = { "congress" => 119, "bill_type" => "hr", "bill_number" => "1", "measure_label" => "H.R. 1", "session" => 1,
             "question" => "On Passage", "result" => "Passed" }
    old = base.merge("vote_id" => "h1", "chamber" => "house", "roll_number" => 5, "vote_date" => "2025-02-01",
                     "measure_title" => "Old Title", "latest_action_date" => "2025-02-02", "latest_action_text" => "Passed House.")
    new = base.merge("vote_id" => "s1", "chamber" => "senate", "roll_number" => 3, "vote_date" => "2025-03-01",
                     "measure_title" => " ", "latest_action_date" => nil, "latest_action_text" => nil)
    views = { "s1" => { "summary" => { "html" => "<p>S</p>" }, "bill_path" => [{ "label" => "Introduced" }] } }
    page = Yan.bill_page([new, old], views)
    assert_equal ["/bills/119/hr-1/", "H.R. 1", "House bill", "Old Title", "s1"],
                 [page["url"], page["label"], page["type_name"], page["title"], page["vote"]["vote_id"]]
    assert_equal({ "text" => "Passed House.", "date" => Date.new(2025, 2, 2) }, page["latest_action"])
    assert_equal "<p>S</p>", page["summary"]["html"]
    assert_equal %w[h1 s1], page["measure_votes"]["rows"].map { |r| r["vote_id"] }
    assert_equal [1, 1], page["measure_votes"].values_at("house", "senate")
    # A date that isn't ISO is left out; the action still shows.
    odd = Yan.bill_page([old.merge("latest_action_date" => "Feb. 2")], {})
    assert_equal({ "text" => "Passed House.", "date" => nil }, odd["latest_action"])
  end

  def test_page_shows_the_measure_and_links_from_vote_and_area_pages
    v = EscapingTest::VOTE.merge("measure_label" => "H.R. 1", "bill_number" => "1", "policy_area" => "Health",
                                 "introduced_date" => "2025-01-02", "cosponsor_count" => 1,
                                 "latest_action_date" => "2025-01-04", "latest_action_text" => %q(Referred to <b>"Rules"</b> & more.))
    senate = v.merge("vote_id" => "s119-1-0002", "chamber" => "senate", "roll_number" => 2, "vote_date" => "2025-01-05",
                     "question" => "On the Motion to Proceed")
    doc = EscapingTest::DOC.merge("path" => PATH, "summary" => { "html" => "<p>What it does.</p>", "version" => "Introduced in House" })
    nomination = EscapingTest::VOTE.merge("vote_id" => "s119-1-0003", "chamber" => "senate", "roll_number" => 3,
                                          "bill_type" => nil, "measure_number" => "PN5", "measure_label" => "PN5")
    built = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC], [senate, doc], [nomination, EscapingTest::DOC]])
    assert_equal ["/bills/119/hr-1/index.html"], built.keys.grep(%r{\A/bills/\d})
    page = without_footer(built.fetch("/bills/119/hr-1/index.html"))
    assert_includes page, "H.R. 1 · House bill · 119th Congress"
    assert_includes page, %(<h1 class="vote-h">A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office</h1>)
    assert_includes page, "Introduced by"
    assert_includes page, "on Jan. 2, 2025 · 1 cosponsor</p>"
    assert_includes page, %(Policy area: <a class="link" href="/policy-areas/health/">Health</a>)
    assert_includes page, "Latest action, Jan. 4, 2025: Referred to &lt;b&gt;&quot;Rules&quot;&lt;/b&gt; &amp; more."
    refute_includes page, "<b>"
    # The path, with no step marked as this vote's.
    assert_includes page, "Path of H.R. 1"
    refute_includes page, "This vote"
    refute_includes page, 'aria-current="step"'
    # Both roll calls, each linked.
    assert_includes page, "2 roll calls, procedural votes included: 1 in the House, 1 in the Senate."
    assert_includes page, %(<a class="headline-link" href="/votes/119/house/1/1/">On Passage</a>)
    assert_includes page, %(<a class="headline-link" href="/votes/119/senate/1/2/">On the Motion to Proceed</a>)
    # The summary from the newest roll call's file, behind a toggle.
    assert_includes page, "Version: Introduced in House."
    assert_includes page, %(<summary class="small">Read the summary</summary>)
    assert_includes page, "<p>What it does.</p>"
    assert_includes page, %(<a class="more" href="https://www.congress.gov/bill/119th-congress/house-bill/1/text">Full text on Congress.gov →</a>)
    assert_includes page, '<a href="/votes/" aria-current="page">Votes</a>'
    assert_includes page, 'data-pagefind-filter="Show:Bills"'
    vote_page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes vote_page, %(<a class="more" href="/bills/119/hr-1/" data-pagefind-ignore>Page for H.R. 1 →</a>)
    refute_includes built.fetch("/votes/119/senate/1/3/index.html"), "/bills/119/"
    assert_includes built.fetch("/policy-areas/health/index.html"), %(<a class="link" href="/bills/119/hr-1/">)
  end

  # One roll call; no sponsor, summary, latest action or Congress.gov link on record.
  def test_a_bare_measure_with_one_roll_call
    v = EscapingTest::VOTE.merge("bill_type" => "sres", "bill_number" => "7", "measure_label" => "S.Res. 7",
                                 "measure_title" => "", "sponsor_bioguide_id" => nil, "congress_gov_url" => nil)
    page = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]]).fetch("/bills/119/sres-7/index.html")
    assert_includes page, %(<h1 class="vote-h">S.Res. 7</h1>)
    assert_includes page, "S.Res. 7 · Senate resolution · 119th Congress"
    assert_includes page, "1 roll call: 1 in the House."
    assert_includes page, "No Congressional Research Service summary of S.Res. 7 is available."
    %w[Introduced\ by Latest\ action Path\ of Official\ sources Versions\ of].each { |s| refute_includes page, s }
  end

  VERSIONS = {
    "bill_id" => "119-hr-1",
    "text_versions" => [
      { "version" => "Engrossed in House", "date" => "2025-05-22", "text_url" => "https://www.congress.gov/eh.htm",
        "pdf_url" => "https://www.congress.gov/eh.pdf" },
      { "version" => "Engrossed Amendment Senate", "date" => "2025-07-01", "text_url" => "javascript:alert(1)",
        "pdf_url" => "https://www.congress.gov/eas.pdf" },
      { "version" => "Enrolled Bill", "date" => nil, "text_url" => nil, "pdf_url" => nil },
      { "version" => " ", "date" => "2025-07-04", "text_url" => nil, "pdf_url" => nil }
    ],
    "summaries" => [
      { "version" => "Introduced in House", "version_code" => "00", "date" => "2025-05-20", "same_as_previous" => false,
        "html" => "<p>First <b>one</b></p>" },
      { "version" => "Reported to House", "version_code" => "07", "date" => "2025-05-20", "same_as_previous" => true,
        "html" => nil },
      { "version" => "Passed House", "version_code" => "53", "date" => "2025-05-22", "same_as_previous" => true,
        "html" => nil },
      { "version" => "Passed Senate", "version_code" => "55", "date" => "2025-07-01", "same_as_previous" => false,
        "html" => "<p>\u200B</p>" },
      { "version" => "Senate again", "version_code" => "55", "date" => "2025-07-02", "same_as_previous" => true,
        "html" => nil },
      { "version" => "Public Law", "version_code" => "49", "date" => "2025-07-04", "same_as_previous" => false,
        "html" => "<p>Law <script>x</script></p>" }
    ]
  }.freeze

  # Text versions keep only web links and named versions; a repeated summary points to the
  # first of its run, and a blank one is left out with the repeats of it.
  def test_versions_view_lists_text_versions_and_crs_summaries
    view = Yan.bill_versions_view(VERSIONS)
    assert_equal [["Engrossed in House", Date.new(2025, 5, 22), "https://www.congress.gov/eh.htm", "https://www.congress.gov/eh.pdf"],
                  ["Engrossed Amendment Senate", Date.new(2025, 7, 1), nil, "https://www.congress.gov/eas.pdf"],
                  ["Enrolled Bill", nil, nil, nil]],
                 view["texts"].map { |t| t.values_at("version", "date", "text_url", "pdf_url") }
    assert_equal [["Introduced in House", "<p>First <b>one</b></p>", nil],
                  ["Reported to House", nil, "Introduced in House"],
                  ["Passed House", nil, "Introduced in House"],
                  ["Public Law", "<p>Law &lt;script&gt;x&lt;/script&gt;</p>", nil]],
                 view["summaries"].map { |s| s.values_at("version", "html", "same_as") }
  end

  def test_versions_view_is_nil_without_a_file_or_anything_to_show
    assert_nil Yan.bill_versions_view(nil)
    assert_nil Yan.bill_versions_view({ "text_versions" => [], "summaries" => [] })
    assert_nil Yan.bill_versions_view({ "text_versions" => [{ "version" => "" }],
                                        "summaries" => [{ "html" => "<p> </p>", "same_as_previous" => false }] })
  end

  def test_page_lists_versions_when_the_chambers_passed_different_ones
    v = EscapingTest::VOTE.merge("measure_label" => "H.R. 1", "bill_number" => "1")
    built = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]], bill_files: { "119-hr-1" => VERSIONS })
    page = without_footer(built.fetch("/bills/119/hr-1/index.html"))
    assert_includes page, %(<h2 id="versions-h" class="section-h sm">Versions of H.R. 1</h2>)
    assert_includes page, "The House and Senate passed different versions of H.R. 1."
    assert_includes page, %(<a class="link" href="/how/amendments-between-chambers/">)
    assert_includes page, %(Engrossed in House <span class="soft nums">· May 22, 2025</span>)
    assert_includes page, %(<a class="link" href="https://www.congress.gov/eh.htm">Text</a> · <a class="link" href="https://www.congress.gov/eh.pdf">PDF</a>)
    assert_includes page, %(<a class="link" href="https://www.congress.gov/eas.pdf">PDF</a>)
    refute_includes page, "javascript:"
    assert_includes page, %(<summary class="small">Introduced in House, May 20, 2025</summary>)
    assert_includes page, "Passed House, May 22, 2025: same summary as for the Introduced in House version."
    refute_includes page, "Passed Senate"
    assert_includes page, "<p>Law &lt;script&gt;x&lt;/script&gt;</p>"
    # Another measure, with no file, has no such section.
    other = EscapingTest::VOTE.merge("vote_id" => "h119-1-0009", "roll_number" => 9, "bill_number" => "2",
                                     "measure_label" => "H.R. 2")
    built = build_site([EscapingTest::MEMBER], [[other, EscapingTest::DOC]], bill_files: { "119-hr-1" => VERSIONS })
    refute_includes built.fetch("/bills/119/hr-2/index.html"), "Versions of"
  end
end

# /votes/laws/ and /activity/'s latest laws and vetoes (Yan.laws_and_vetoes).
class LawsAndVetoesTest < Minitest::Test
  include SiteBuild

  def outcome(label, date, outcome: "became_law", law_number: nil, law_type: nil, over_veto: false,
              vote_id: nil, title: "A title")
    { "outcome_id" => "#{label}:#{outcome}", "outcome" => outcome, "outcome_date" => date,
      "congress" => 119, "bill_type" => "hr", "bill_number" => label[/\d+/], "measure_label" => label,
      "title" => title, "law_type" => law_type, "law_number" => law_number, "over_veto" => over_veto,
      "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/house-bill/#{label[/\d+/]}",
      "vote_id" => vote_id }
  end

  def test_labels_each_outcome_in_congress_gov_terms
    labels = [
      outcome("H.R. 1", "2026-12-05", law_number: "119-45", law_type: "public"),
      outcome("H.R. 2", "2026-12-05", law_number: "119-1", law_type: "private"),
      outcome("H.R. 3", "2026-12-04"),
      outcome("H.R. 4", "2026-12-04", law_number: "119-30", law_type: "public", over_veto: true),
      outcome("H.R. 4", "2026-11-04", outcome: "vetoed"),
      outcome("H.R. 5", "2026-11-01", outcome: "pocket_vetoed")
    ].map { |o| Yan.outcome_label(o) }
    assert_equal ["Became Public Law 119-45", "Became Private Law 119-1", "Became law",
                  "Became Public Law 119-30 over the President's veto", "Vetoed by the President", "Pocket vetoed"],
                 labels
  end

  def test_groups_by_day_counts_each_kind_and_links_vote_pages
    votes = { "h119-1-0001" => { "url" => "/votes/119/house/1/1/" } }
    view = Yan.laws_and_vetoes([outcome("H.R. 1", "2026-12-05", vote_id: "h119-1-0001"),
                                outcome("H.R. 2", "2026-12-05", vote_id: "h119-1-0099"),
                                outcome("H.R. 3", "2026-11-04", outcome: "vetoed")], votes)
    assert_equal [["2026-12-05", ["H.R. 1", "H.R. 2"]], ["2026-11-04", ["H.R. 3"]]],
                 view["days"].map { |d| [d["date"], d["outcomes"].map { |o| o["measure_label"] }] }
    assert_equal ["/votes/119/house/1/1/", nil], view["days"].first["outcomes"].map { |o| o["vote_url"] }
    assert_equal [3, 2, 1], [view["count"], view["laws"], view["vetoes"]]
    # Before the pipeline first exports the file.
    assert_equal({ "days" => [], "recent" => [], "count" => 0, "laws" => 0, "vetoes" => 0 },
                 Yan.laws_and_vetoes(nil, {}))
  end

  def test_page_activity_and_votes_list_link_them_and_escape_titles
    laws = [outcome("H.R. 7", "2026-12-05", law_number: "119-45", law_type: "public", vote_id: "h119-1-0001",
                    title: SenateActionsTest::ODD),
            outcome("H.R. 8", "2026-12-01", outcome: "vetoed")]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], laws: laws)
    page = without_footer(built.fetch("/votes/laws/index.html"))
    assert_includes page, "1 law · 1 veto"
    assert_includes page, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co"
    refute_includes page, "<ss>"
    assert_includes page, %(Became Public Law 119-45 · <a class="link" href="/votes/119/house/1/1/">Latest roll call on H.R. 7</a>)
    assert_includes page, "Vetoed by the President"
    assert_includes page, %(<h2 id="d-2026-12-01" class="section-h sm nums">Dec. 1, 2026</h2>)
    activity = built.fetch("/activity/index.html")
    assert_includes activity, 'id="laws"'
    assert_includes activity, "H.R. 7 · Dec. 5, 2026"
    assert_includes activity, %(<a class="link" href="/votes/laws/">All 1 law and 1 veto</a>)
    assert_includes built.fetch("/votes/index.html"), 'href="/votes/laws/"'
  end

  def test_no_file_yet_leaves_the_links_out
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes built.fetch("/activity/index.html"), 'id="laws"'
    refute_includes without_footer(built.fetch("/votes/index.html")), 'href="/votes/laws/"'
    assert_includes built.fetch("/votes/laws/index.html"), "None listed yet."
    refute_includes built.fetch("/votes/laws/index.html"), "Awaiting the President"
  end

  def awaiting(label, presented, deadline, vote_id: nil, title: "A title")
    { "bill_id" => "119-hr-#{label[/\d+/]}", "congress" => 119, "bill_type" => "hr", "bill_number" => label[/\d+/],
      "measure_label" => label, "presented_date" => presented, "deadline_date" => deadline, "title" => title,
      "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/house-bill/#{label[/\d+/]}",
      "vote_id" => vote_id }
  end

  def test_awaiting_the_president_marks_ended_deadlines_and_links_vote_pages
    votes = { "h119-1-0001" => { "url" => "/votes/119/house/1/1/" } }
    view = Yan.awaiting_president([awaiting("H.R. 1", "2026-12-04", "2026-12-16", vote_id: "h119-1-0001"),
                                   awaiting("H.R. 2", "2026-12-08", "2026-12-19", vote_id: "h119-1-0099")],
                                  votes, Time.new(2026, 12, 17, 0, 30, 0, "-05:00"))
    assert_equal [["H.R. 1", true, "/votes/119/house/1/1/"], ["H.R. 2", false, nil]],
                 view.map { |a| [a["measure_label"], a["ended"], a["vote_url"]] }
    # On the last day itself, the ten days haven't ended.
    assert_equal [false], Yan.awaiting_president([awaiting("H.R. 1", "2026-12-04", "2026-12-16")], {},
                                                 Time.new(2026, 12, 16, 23, 59, 0, "-05:00")).map { |a| a["ended"] }
    assert_equal [], Yan.awaiting_president(nil, {}, Time.new(2026, 12, 17))
  end

  def test_page_lists_measures_awaiting_the_president_above_outcomes
    pending = [awaiting("H.R. 7", "2026-12-04", "2026-12-16", vote_id: "h119-1-0001", title: SenateActionsTest::ODD),
               awaiting("H.R. 8", "2026-12-10", "2026-12-22", title: nil)]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], awaiting: pending,
                       laws: [outcome("H.R. 9", "2026-12-01")], time: Time.new(2026, 12, 18, 9, 0, 0, "-05:00"))
    page = without_footer(built.fetch("/votes/laws/index.html"))
    assert_includes page, %(<h2 id="awaiting-h" class="section-h sm">Awaiting the President</h2>)
    assert page.index("Awaiting the President") < page.index("Dec. 1, 2026")
    assert_includes page, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co"
    assert_includes page, "Presented Dec. 4, 2026 · Ten days ended Dec. 16, 2026; no outcome recorded yet · " +
                          '<a class="link" href="/votes/119/house/1/1/">Latest roll call on H.R. 7</a>'
    assert_includes page, "Presented Dec. 10, 2026 · Ten days end Dec. 22, 2026</span>"
    # No title: the citation stands in, linked to Congress.gov.
    assert_includes page, %(<a class="link" href="https://www.congress.gov/bill/119th-congress/house-bill/8">H.R. 8</a>)
  end
end

# /supreme-court/ (Yan.court_arguments).
class BillFunnelTest < Minitest::Test
  include SiteBuild

  STEPS = %w[introduced past_committee passed_one_chamber passed_both_chambers became_law].freeze

  # bill_funnel.json as the export writes it: per Congress, rows for each group's steps,
  # [measures, measures_at_same_point] per step.
  def funnel(newest: 119, as_of: "2026-12-14", days: 710, congresses: {})
    stages = congresses.flat_map do |congress, groups|
      groups.flat_map do |group, counts|
        counts.each_with_index.map do |(whole, at_point), i|
          { "funnel_id" => "#{congress}-#{group}:#{STEPS[i]}", "congress" => congress, "measure_group" => group,
            "stage" => STEPS[i], "stage_order" => i + 1, "measures" => whole, "measures_at_same_point" => at_point,
            "term_start_date" => "#{1787 + 2 * congress}-01-03",
            "same_point_date" => (Date.new(1787 + 2 * congress, 1, 3) + days).iso8601 }
        end
      end
    end
    { "newest_congress" => newest, "as_of_date" => as_of, "days_into_term" => days, "stages" => stages }
  end

  SAMPLE = {
    119 => { "bills" => [[12_000, 12_000], [600, 600], [400, 400], [170, 170], [165, 165]],
             "concurrent_resolutions" => [[60, 60], [5, 5], [20, 20], [8, 8]],
             "simple_resolutions" => [[1_500, 1_500], [200, 200], [300, 300]] },
    118 => { "bills" => [[14_000, 13_000], [900, 700], [700, 500], [300, 200], [274, 180]],
             "concurrent_resolutions" => [[50, 48], [4, 4], [15, 14], [6, 5]],
             "simple_resolutions" => [[1_600, 1_550], [250, 240], [350, 340]] }
  }.freeze

  def test_view_puts_the_newest_congress_first_with_shares_of_those_introduced
    view = Yan.bill_funnel(funnel(congresses: SAMPLE))
    bills = view["groups"].first
    assert_equal "Bills and joint resolutions", bills["label"]
    assert_equal [119, 118], bills["congresses"].map { |c| c["congress"] }
    newest, past = bills["congresses"]
    assert newest["is_newest"]
    assert_nil newest["whole"]
    assert_equal ["13,000", "700", "500", "200", "180"], past["at_point"].map { |c| c["count_label"] }
    assert_equal [nil, "5.4%", "3.8%", "1.5%", "1.4%"], past["at_point"].map { |c| c["share_label"] }
    assert_equal ["14,000", "900", "700", "300", "274"], past["whole"].map { |c| c["count_label"] }
    assert_equal "2024-12-13", past["same_point_date"]
    # Each group goes only as far as it can.
    assert_equal [5, 4, 3], view["groups"].map { |g| g["steps"].size }
  end

  def test_lead_bars_are_the_newest_congress_bills_with_a_visible_minimum
    lead = Yan.bill_funnel(funnel(congresses: { 119 => { "bills" => [[1000, 1000], [50, 50], [10, 10], [2, 2], [0, 0]] } }))["lead"]
    assert_equal ["Introduced", "Past committee", "Passed one chamber", "Passed both chambers", "Became law"],
                 lead.map { |s| s["label"] }
    assert_equal [100.0, 5.0, 1.0, 0.5, 0], lead.map { |s| s["width"] }
    assert_equal [nil, "5.0%", "1.0%", "0.2%", "0.0%"], lead.map { |s| s["share"] }
  end

  def test_view_leaves_out_a_congress_with_no_rows_in_a_group_and_fills_missing_steps_with_zero
    view = Yan.bill_funnel(funnel(congresses: {
      119 => { "bills" => [[10, 10], [2, 2]] },
      118 => { "bills" => [[0, 0]], "simple_resolutions" => [[5, 5]] }
    }))
    bills, concurrent, simple = view["groups"]
    assert_equal [[10, 2, 0, 0, 0], [0, 0, 0, 0, 0]], bills["congresses"].map { |c| c["at_point"].map { |x| x["count"] } }
    # None introduced: no shares rather than a division by zero.
    assert_equal [nil] * 5, bills["congresses"].last["at_point"].map { |x| x["share_label"] }
    assert_empty concurrent["congresses"]
    assert_equal [118], simple["congresses"].map { |c| c["congress"] }
  end

  def test_counts_are_grouped_by_thousands
    assert_equal ["0", "999", "1,000", "1,234,567"], [0, 999, 1000, 1_234_567].map { |n| Yan.with_commas(n) }
  end

  def test_view_is_nil_before_the_first_download
    assert_nil Yan.bill_funnel(nil)
    assert_nil Yan.bill_funnel({ "newest_congress" => nil, "as_of_date" => nil, "days_into_term" => nil, "stages" => [] })
  end

  def test_page_shows_the_funnel_and_a_table_per_group
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], funnel: funnel(congresses: SAMPLE))
    page = without_footer(built.fetch("/bills/index.html"))
    assert_includes page, "119th Congress through Dec. 14, 2026, day 711 of its two-year term."
    assert_includes page, %(<span style="width: 1.38%"></span>)
    assert_includes page, %(165 <span class="soft">(1.4%)</span>)
    %w[bills concurrent-resolutions simple-resolutions].each { |id| assert_includes page, %(<section id="#{id}">) }
    assert_includes page, %(<tr class="is-current"><th scope="row">119th</th>)
    assert_includes page, "<td>Dec. 13, 2024</td>"
    refute_includes page, "has no measures in the bill status data yet"
    refute_includes page, "aren't available yet"
    assert_includes built.fetch("/how/bills/index.html"), '<a href="/bills/">How far bills get</a>'
  end

  def test_page_says_when_the_new_congress_has_no_measures_yet
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], congress: 120,
                       funnel: funnel(congresses: SAMPLE))
    assert_includes built.fetch("/bills/index.html"),
                    "The 120th Congress has no measures in the bill status data yet, so the newest Congress counted here is the 119th."
  end

  def test_page_without_the_file_says_so
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    page = built.fetch("/bills/index.html")
    assert_includes page, "These counts aren't available yet."
    refute_includes page, "<table"
    refute_includes page, %(class="funnel)
    # The sections, and so the contents list, don't depend on the data.
    assert_includes page, %(<li><a href="#simple-resolutions">Simple resolutions</a></li>)
  end
end
