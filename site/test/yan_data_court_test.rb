# Tests for _plugins/yan_data.rb: court. Run all with `make sitetest`.

require_relative "yan_data_helper"

class CourtArgumentsTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 7, 12, 0, 0, "-05:00")

  def argument(docket, date, name: "A v. B", argued: false, **links)
    { "docket" => docket, "case_name" => name, "case_name_source" => argued ? "argument_list" : "docket",
      "argument_date" => date, "is_argued" => argued, "term" => 2026, "lower_court" => "Court X",
      "docket_url" => "https://www.supremecourt.gov/docket/docketfiles/html/public/#{docket}.html",
      "question_presented_url" => nil, "transcript_url" => nil, "audio_url" => nil, "argued_with" => [] }
      .merge(links.transform_keys(&:to_s))
  end

  def test_splits_upcoming_from_this_terms_argued_by_day
    view = Yan.court_arguments([
      argument("24-9", "2026-04-20", argued: true), # last term
      argument("25-1", "2026-11-30", argued: true), argument("25-2", "2026-11-30", argued: true),
      argument("25-3", "2026-12-02"), # past, not yet recorded as argued
      argument("25-4", "2026-12-07", argued: true), argument("25-8", "2026-12-07"),
      argument("25-5", "2026-12-09"),
      argument("25-6", "2027-01-11", name: " "), argument("25-7", "soon")
    ], NOW)
    assert_equal 2026, view["term"]
    assert_equal [["Monday, Dec. 7, 2026", %w[25-8]], ["Wednesday, Dec. 9, 2026", %w[25-5]]],
                 view["upcoming"].map { |d| [d["day"], d["cases"].map { |c| c["docket"] }] }
    # 25-3 is in neither list: nothing records that it was argued.
    assert_equal [["2026-12-07", %w[25-4]], ["2026-11-30", %w[25-1 25-2]]],
                 view["argued"].map { |d| [d["date"], d["cases"].map { |c| c["docket"] }] }
    assert_equal 3, view["argued_count"]
    # Before the pipeline first exports the file.
    assert_equal({ "term" => 2026, "upcoming" => [], "argued" => [], "argued_count" => 0 },
                 Yan.court_arguments(nil, NOW))
  end

  def test_keeps_only_web_links
    line = Yan.court_arguments([argument("25-1", "2026-12-08", transcript_url: "javascript:alert(1)",
                                         audio_url: "https://www.supremecourt.gov/oral_arguments/audio/2026/25-1")],
                               NOW)["upcoming"].first["cases"].first
    assert_nil line["transcript_url"]
    assert_equal "https://www.supremecourt.gov/oral_arguments/audio/2026/25-1", line["audio_url"]
  end

  def test_page_lists_cases_with_their_links_and_escapes_names
    court = [
      argument("25-238", "2026-12-02", name: "Viramontes v. Cook County", argued: true, argued_with: ["25-566"],
               question_presented_url: "https://www.supremecourt.gov/qp/25-00238qp.pdf",
               transcript_url: "https://www.supremecourt.gov/oral_arguments/argument_transcripts/2026/25-238_jiek.pdf",
               audio_url: "https://www.supremecourt.gov/oral_arguments/audio/2026/25-238"),
      argument("25-1017", "2026-12-08", name: SenateActionsTest::ODD, argued_with: ["25-1018"])
    ]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], court: court, time: NOW)
    page = without_footer(built.fetch("/supreme-court/index.html"))
    assert_includes page, "October Term 2026"
    assert_includes page, %(<h3 class="small soft">Tuesday, Dec. 8, 2026</h3>)
    assert_includes page, "No. 25-238 · Argued with No. 25-566"
    assert_includes page, "No. 25-1017 · To be heard with No. 25-1018"
    assert_includes page, %(<a class="link" href="https://www.supremecourt.gov/docket/docketfiles/html/public/25-238.html">Viramontes v. Cook County</a>)
    assert_includes page, %(<a class="link" href="https://www.supremecourt.gov/qp/25-00238qp.pdf">Question presented</a>)
    assert_includes page, ">Transcript</a>"
    assert_includes page, ">Audio</a>"
    assert_includes page, "From the Court X"
    assert_includes page, "1 case, latest first."
    assert_includes page, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co"
    refute_includes page, "<ss>"
    assert_includes without_footer(built.fetch("/explore/index.html")), '<a href="/supreme-court/">Supreme Court oral arguments</a>'
  end

  # /schedule/ lists the next five argument days, linking to the full page;
  # with nothing scheduled it has no Supreme Court tab.
  def test_schedule_lists_the_next_five_argument_days
    days = (8..13).map { |d| argument("25-#{d}", format("2026-12-%02d", d), name: "Case #{SenateActionsTest::ODD}") }
    build = ->(court) { build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], court: court, time: NOW)["/schedule/index.html"] }
    page = build.(days)
    assert_equal %w[floor court], page.scan(/data-panel-tab="(\w+)"/).flatten
    panel = page[%r{<div id="court" data-panel.*?</section>}m]
    assert_equal (8..12).map { |d| "No. 25-#{d}" }, panel.scan(/No\. 25-\d+/)
    assert_includes panel, "The next five argument days are shown."
    assert_includes panel, '<a class="link" href="/supreme-court/">'
    assert_includes panel, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess"
    refute_includes panel, "<ss>"
    refute_includes build.(days.first(5)), "The next five argument days are shown."
    refute_includes build.([argument("25-1", "2026-11-30", argued: true)]), 'id="court"'
  end

  # The tabs, in order, and the intro's last sentence name what's listed.
  def test_schedule_tabs_and_intro_match_what_is_listed
    closed = [{ "meeting_id" => "s-1", "chamber" => "senate", "meeting_time_et" => "2026-12-08T10:00:00",
                "title" => "A closed briefing", "committees" => [] }]
    case_ahead = [argument("25-1", "2026-12-08")]
    [[closed, case_ahead, %w[floor committees court], "Committee meetings and upcoming Supreme Court arguments are listed too."],
     [closed, nil, %w[floor committees], "Committee meetings are listed too."],
     [nil, case_ahead, %w[floor court], "Upcoming Supreme Court arguments are listed too."],
     [nil, nil, [], "the item links to it."]].each do |meetings, court, tabs, ending|
      page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                        closed_meetings: meetings, court: court, time: NOW)["/schedule/index.html"]
      assert_equal tabs, page.scan(/data-panel-tab="(\w+)"/).flatten
      assert_includes page[%r{<section class="vote-head">.*?</section>}m], "#{ending}</p>"
    end
  end

  def test_no_file_yet_says_none_scheduled
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], time: NOW)
    page = built.fetch("/supreme-court/index.html")
    assert_includes page, "No arguments scheduled yet."
    refute_includes page, "Argued this term"
    # No board screen, card or link without a case this week.
    refute_includes built.fetch("/board/index.html"), 'data-screen="court"'
    refute_includes built.fetch("/keep-up/index.html"), "screen=court"
    refute_includes page, "screen=court"
  end

  # Today's cases (argued ones first) and the next six days', the first few days only.
  def test_board_court_keeps_todays_argued_and_caps_the_days
    court = Yan.court_arguments([
      argument("25-1", "2026-12-04", argued: true), # last week
      argument("25-2", "2026-12-07"), argument("25-3", "2026-12-07", argued: true),
      argument("25-4", "2026-12-08"), argument("25-5", "2026-12-09"), argument("25-6", "2026-12-10"),
      argument("25-7", "2026-12-13"), # the last of the six days ahead
      argument("25-8", "2026-12-14") # past them
    ], NOW)
    board = Yan.board_court(court, NOW)
    assert_equal [["Monday, Dec. 7, 2026", %w[25-3 25-2]], ["Tuesday, Dec. 8, 2026", %w[25-4]],
                  ["Wednesday, Dec. 9, 2026", %w[25-5]], ["Thursday, Dec. 10, 2026", %w[25-6]]],
                 board["days"].map { |d| [d["day"], d["cases"].map { |c| c["docket"] }] }
    assert_equal 1, board["more"]
    # The window's last day (six days ahead) is in; the day after isn't.
    edge = Yan.court_arguments([argument("25-7", "2026-12-13"), argument("25-8", "2026-12-14")], NOW)
    assert_equal [["2026-12-13", %w[25-7]]],
                 Yan.board_court(edge, NOW)["days"].map { |d| [d["date"], d["cases"].map { |c| c["docket"] }] }
    assert_equal 0, Yan.board_court(Yan.court_arguments([argument("25-4", "2026-12-08")], NOW), NOW)["more"]
    # Between sittings: the next argument is weeks off, so no screen.
    assert_nil Yan.board_court(Yan.court_arguments([argument("25-1", "2026-12-04", argued: true),
                                                    argument("25-9", "2027-01-11")], NOW), NOW)
    assert_nil Yan.board_court(Yan.court_arguments(nil, NOW), NOW)
  end

  def test_board_shows_them_after_the_hearings_screen_with_text_escaped
    court = [
      argument("25-840", "2026-12-07", name: "Partners v. Ferguson", argued: true,
               transcript_url: "https://www.supremecourt.gov/oral_arguments/argument_transcripts/2026/25-840_x.pdf"),
      argument("25-238", "2026-12-08", name: "Viramontes v. Cook County", argued_with: ["25-566"]),
      argument("25-1017", "2026-12-09", name: SenateActionsTest::ODD)
    ]
    hearing = { "meeting_id" => "h-1", "chamber" => "house", "meeting_time_et" => "2026-12-08T10:00:00",
                "meeting_status" => "scheduled", "title" => "Hearing", "committees" => [] }
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], court: court,
                       hearings: [hearing], time: NOW)
    html = built.fetch("/board/index.html")
    assert_equal %w[today votes floor hearings court], html.scan(/data-screen="([^"]+)"/).flatten.first(5)
    screen = html[%r{<section class="board-screen" data-screen="court".*?</section>}m]
    assert_includes screen, '<h2 id="b-court-h" class="board-h">Supreme Court oral arguments</h2>'
    assert_equal ["Monday, Dec. 7, 2026", "Tuesday, Dec. 8, 2026", "Wednesday, Dec. 9, 2026"],
                 screen.scan(%r{<h3 class="board-sub">([^<]+)</h3>}).flatten
    assert_includes screen, '<span class="kicker muted nums">No. 25-840 · Argued</span>'
    assert_includes screen, '<span class="kicker muted nums">No. 25-238 · To be heard with No. 25-566</span>'
    assert_includes screen, '<span class="kicker muted nums">No. 25-1017</span>'
    assert_includes screen, %(<a class="link" href="https://www.supremecourt.gov/docket/docketfiles/html/public/25-238.html">Viramontes v. Cook County</a>)
    assert_includes screen, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co"
    refute_includes screen, "<ss>"
    # No lower court or file links on the wall display.
    refute_includes screen, "Court X"
    refute_includes screen, "Transcript"
    refute_includes screen, "more day"
    # A fifth day of arguments in the window: four shown, one counted.
    more = court + [argument("25-9", "2026-12-10"), argument("25-10", "2026-12-11")]
    fifth = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], court: more, time: NOW)
              .fetch("/board/index.html")[%r{<section class="board-screen" data-screen="court".*?</section>}m]
    assert_equal 4, fifth.scan('<h3 class="board-sub">').size
    assert_includes fifth, "And 1 more day of arguments."
    # /keep-up/ shows the screen's card after the hearings screen's, with its picture.
    keep = built.fetch("/keep-up/index.html")
    assert_equal %w[today votes floor hearings court], keep.scan(%r{<dt><a href="/board/\?screen=(\w+)">}).flatten.first(5)
    assert_includes keep, 'src="/assets/img/board/court.webp"'
    assert File.exist?(File.join(SiteBuild::SOURCE, "assets/img/board/court.webp"))
    # The Supreme Court page links the screen.
    assert_includes built.fetch("/supreme-court/index.html"), '<a class="link" href="/board/?screen=court">status board</a>'
  end
end
