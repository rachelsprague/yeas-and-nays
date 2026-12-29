# Tests for _plugins/yan_data.rb: how pages. Run all with `make sitetest`.

require_relative "yan_data_helper"

# The missed votes page states each chamber's median and how many members
# missed more than 10%, from the current Congress's members with roll calls.
class MissedVotesPageTest < Minitest::Test
  include SiteBuild

  def member(id, chamber, pct, extra = {})
    EscapingTest::MEMBER.merge("bioguide_id" => id, "chamber" => chamber, "roll_calls" => 100,
                               "missed_votes_pct" => pct).merge(extra)
  end

  def page(members)
    build_site(members, [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/how/missed-votes/index.html")
  end

  def test_each_chamber_gives_its_median_and_members_over_ten_percent
    html = page([member("A000001", "house", 2.0), member("A000002", "house", 12.5), member("A000003", "house", 30.0),
                 member("S000001", "senate", 4.0),
                 # None counts: no roll calls yet, under a tenth of the most, or last in an earlier Congress.
                 member("A000006", "house", 50.0, "roll_calls" => 9),
                 member("A000004", "house", 50.0, "roll_calls" => 0),
                 member("A000005", "house", 50.0, "last_congress" => 118)])
    assert_includes html, "The median member missed 12.5% of roll calls, among 3 members. 2 members missed more than 10%."
    assert_includes html, "The median member missed 4.0% of roll calls, among 1 member. 0 members missed more than 10%."
    assert html.index("<dt>House</dt>") < html.index("<dt>Senate</dt>")
  end

  def test_even_count_median_is_the_mean_of_the_middle_two_and_ten_percent_is_not_over
    html = page([member("A000001", "house", 2.0), member("A000002", "house", 10.0)])
    assert_includes html, "The median member missed 6.0% of roll calls, among 2 members. 0 members missed more than 10%."
  end

  def test_one_member_over_ten_percent_is_singular
    assert_includes page([member("A000001", "house", 11.0)]), "1 member missed more than 10%."
  end

  def test_no_current_members_leaves_out_the_figures
    html = page([member("A000001", "house", 2.0, "last_congress" => 118)])
    refute_includes html, 'id="typical"'
    assert_includes html, 'id="rules"'
  end

  def test_member_tile_and_about_link_here
    pages = build_site([member("Z000001", "house", 2.0)], [[EscapingTest::VOTE, EscapingTest::DOC]])
    assert_includes pages.fetch("/members/Z000001/index.html"), %(<a class="link" href="/how/missed-votes/">Missed votes</a>)
    assert_includes without_footer(pages.fetch("/about/methodology/index.html")), %(<a href="/how/missed-votes/">How missed votes work</a>)
  end
end

# How the House and Senate vote: linked from About and How a bill becomes law,
# and each dictionary link lands on an entry.
class VotingPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_about_and_bills_link_it
    assert_includes pages.fetch("/how/voting/index.html"), %(<h1 class="vote-h">How the House and Senate vote</h1>)
    link = %(<a href="/how/voting/">How the House and Senate vote</a>)
    assert_includes without_footer(pages.fetch("/about/methodology/index.html")), link
    assert_includes without_footer(pages.fetch("/how/bills/index.html")), link
  end

  def test_dictionary_links_name_existing_entries
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = pages.fetch("/how/voting/index.html").scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
  end

  def test_definitions_link_lands_on_methodology
    assert_includes without_footer(pages.fetch("/how/voting/index.html")), %(href="/about/methodology/#definitions")
    assert_includes pages.fetch("/about/methodology/index.html"), %(<section id="definitions">)
  end
end

# How the House and Senate differ: linked from About and two other explainers,
# and each dictionary link lands on an entry.
class HouseAndSenatePageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_about_bills_and_voting_link_it
    assert_includes pages.fetch("/how/house-and-senate/index.html"), %(<h1 class="vote-h">How the House and Senate differ</h1>)
    link = %(<a href="/how/house-and-senate/">How the House and Senate differ</a>)
    %w[/about/methodology/ /how/bills/ /how/voting/].each { |url| assert_includes without_footer(pages.fetch("#{url}index.html")), link }
  end

  def test_dictionary_links_name_existing_entries
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = pages.fetch("/how/house-and-senate/index.html").scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
  end
end

# Opening prayers and the chaplains: linked from About and How the House and
# Senate differ, and links back to the latter.
class OpeningPrayersPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_about_and_house_and_senate_link_it
    page = without_footer(pages.fetch("/how/opening-prayers/index.html"))
    assert_includes page, %(<h1 class="vote-h">Opening prayers and the chaplains</h1>)
    assert_includes page, %(<a href="/how/house-and-senate/">How the House and Senate differ</a>)
    link = %(<a href="/how/opening-prayers/">Opening prayers and the chaplains</a>)
    %w[/about/methodology/ /how/house-and-senate/].each { |url| assert_includes without_footer(pages.fetch("#{url}index.html")), link }
  end
end

# Party caucuses and member organizations: listed on the /how/ hub.
class CaucusesPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_hub_links_it
    page = pages.fetch("/how/caucuses/index.html")
    assert_includes page, %(<h1 class="vote-h">Party caucuses and member organizations</h1>)
    assert_includes without_footer(pages.fetch("/how/index.html")), %(<a href="/how/caucuses/">Party caucuses and member organizations</a>)
  end

  def test_internal_links_resolve
    page = pages.fetch("/how/caucuses/index.html")
    %w[/how/house-and-senate/ /how/dictionary/].each { |url| assert_includes pages.keys, "#{url}index.html" }
    page.scan(%r{href="(/how/[^"#]*)"}).flatten.each { |url| assert_includes pages.keys, "#{url}index.html" }
    %w[party cmos informal differences sources].each { |id| assert_includes page, %(<section id="#{id}">) }
  end
end

# When Congress meets: listed on the /how/ hub, and its dictionary links resolve.
class WhenCongressMeetsPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_hub_links_it
    page = pages.fetch("/how/when-congress-meets/index.html")
    assert_includes page, %(<h1 class="vote-h">When Congress meets</h1>)
    assert_includes without_footer(pages.fetch("/how/index.html")), %(<a href="/how/when-congress-meets/">When Congress meets</a>)
  end

  def test_dictionary_links_name_existing_entries
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = pages.fetch("/how/when-congress-meets/index.html").scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
  end
end

# How a new Congress begins: listed on the /how/ hub, linked from the
# opening-day quorum call's definition, and its site links resolve.
class NewCongressPageTest < Minitest::Test
  include SiteBuild

  PATH = "/how/new-congress/index.html"

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_hub_links_it
    assert_includes pages.fetch(PATH), %(<h1 class="vote-h">How a new Congress begins</h1>)
    assert_includes without_footer(pages.fetch("/how/index.html")), %(<a href="/how/new-congress/">How a new Congress begins</a>)
  end

  def test_site_links_resolve
    page = pages.fetch(PATH)
    page.scan(%r{href="(/how/[^"#]*)"}).flatten.each { |url| assert_includes pages.keys, "#{url}index.html" }
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = page.scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
    %w[speaker president-pro-tempore].each do |id|
      assert_includes pages.fetch("/how/leaders/index.html"), %(<section id="#{id}">)
    end
  end
end

# Amendments between the House and Senate: listed on the /how/ hub, and its
# dictionary and section links resolve.
class AmendmentsBetweenChambersPageTest < Minitest::Test
  include SiteBuild

  PATH = "/how/amendments-between-chambers/index.html"

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_hub_links_it
    assert_includes pages.fetch(PATH), %(<h1 class="vote-h">Amendments between the House and Senate</h1>)
    assert_includes without_footer(pages.fetch("/how/index.html")),
                    %(<a href="/how/amendments-between-chambers/">Amendments between the House and Senate</a>)
  end

  def test_dictionary_links_name_existing_entries
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = pages.fetch(PATH).scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
  end

  def test_bills_page_link_names_an_existing_step
    assert_includes pages.fetch(PATH), 'href="/how/bills/#differences"'
    assert_includes pages.fetch("/how/bills/index.html"), 'id="differences"'
  end
end

# War powers resolutions: listed on the /how/ hub, linked from every vote on a
# war powers measure (procedures.yml topics) whatever its question, and listing
# those measures and their roll calls.
class WarPowersPageTest < Minitest::Test
  include SiteBuild

  PATH = "/how/war-powers/index.html"
  VOTE = EscapingTest::VOTE.merge(
    "vote_id" => "s119-2-0005", "chamber" => "senate", "session" => 2, "roll_number" => 5,
    "vote_date" => "2026-01-08", "question" => "On the Motion to Discharge S.J.Res. 98",
    "result" => "Motion to Discharge Agreed to", "bill_type" => "sjres", "bill_number" => 98,
    "measure_label" => "S.J.Res. 98",
    "measure_title" => "A joint resolution to direct the removal of United States Armed Forces from hostilities"
  ).freeze

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC], [VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_hub_links_it
    assert_includes pages.fetch(PATH), %(<h1 class="vote-h">How war powers resolutions work</h1>)
    assert_includes without_footer(pages.fetch("/how/index.html")),
                    %(<a href="/how/war-powers/">How war powers resolutions work</a>)
  end

  def test_vote_page_links_it_beside_its_own_kind_of_vote
    page = pages.fetch("/votes/119/senate/2/5/index.html")
    assert_includes page, %(<span class="procedure-term">Motion to discharge</span>)
    assert_includes page, %(<a class="link small" href="/how/war-powers/" data-pagefind-ignore>How war powers resolutions work</a>)
    refute_includes pages.fetch("/votes/119/house/1/1/index.html"), %(href="/how/war-powers/")
  end

  # A question that matches no kind of vote still links the explainer, since
  # the explainer lists that vote.
  def test_vote_page_links_it_when_the_question_matches_no_kind_of_vote
    odd = VOTE.merge("vote_id" => "s119-2-0006", "roll_number" => 6, "question" => "On an unlisted question")
    page = build_site([EscapingTest::MEMBER], [[odd, EscapingTest::DOC]]).fetch("/votes/119/senate/2/6/index.html")
    refute_includes page, "procedure-term"
    assert_includes page, %(<a class="link small" href="/how/war-powers/" data-pagefind-ignore>How war powers resolutions work</a>)
  end

  def test_lists_the_measure_and_its_roll_call
    page = pages.fetch(PATH)
    assert_includes page, "1 measure with 1 roll call, newest first:"
    assert_includes page, %(<a href="/bills/119/sjres-98/">S.J.Res. 98</a>)
    assert_includes page, %(<a href="/votes/119/senate/2/5/">On the Motion to Discharge S.J.Res. 98</a>: Motion to Discharge Agreed to)
  end

  def test_dictionary_entry_links_it
    assert_includes pages.fetch("/how/dictionary/war_powers_resolution/index.html"), %(href="/how/war-powers/")
  end

  def test_internal_links_resolve
    pages.fetch(PATH).scan(%r{href="(/(?:how|bills|votes)/[^"#]*)"}).flatten.uniq.each do |url|
      assert_includes pages.keys, "#{url}index.html"
    end
  end
end

# About is short; the full sources, definitions and How votes work are on
# /about/methodology/. About sends links to a moved section id on.
class AboutPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_about_links_methodology_and_methodology_links_back
    about = without_footer(pages.fetch("/about/index.html"))
    method = without_footer(pages.fetch("/about/methodology/index.html"))
    assert_includes about, %(<a href="/about/methodology/">Methodology</a>)
    assert_includes method, %(<a class="back" href="/about/" data-pagefind-ignore>)
    assert_includes method, %(<h1 class="vote-h">Methodology</h1>)
  end

  def test_moved_ids_are_forwarded_and_no_page_links_the_old_anchor
    about = pages.fetch("/about/index.html")
    method = pages.fetch("/about/methodology/index.html")
    moved = about[/var moved = \[([^\]]*)\]/, 1].scan(/"([^"]+)"/).flatten
    refute_empty moved
    about_ids = about.scan(/ id="([^"]+)"/).flatten
    method_ids = method.scan(/ id="([^"]+)"/).flatten
    moved.each do |id|
      assert_includes method_ids, id
      refute_includes about_ids, id
    end
    # Every id that left About is in the list.
    %w[definitions procedural-votes party-majority corrections].each { |id| assert_includes moved, id }
    pages.each do |path, html|
      html.scan(%r{href="/about/#([^"]+)"}).flatten.each { |id| refute_includes moved, id, path }
    end
  end
end
