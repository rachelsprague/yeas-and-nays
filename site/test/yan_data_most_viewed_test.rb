# Tests for the home page's most viewed votes (site/index.html, from
# _data/most_viewed.json, written at deploy by `yan most-viewed`).
# Run all with `make sitetest`.

require_relative "yan_data_helper"

class MostViewedHomeTest < Minitest::Test
  include SiteBuild

  VOTE = EscapingTest::VOTE
  SENATE = VOTE.merge("vote_id" => "s119-1-0002", "chamber" => "senate", "roll_number" => 2,
                      "vote_date" => "2025-01-04", "question" => "On the Nomination")

  def home(most_viewed)
    pages = build_site([EscapingTest::MEMBER], [[VOTE, EscapingTest::DOC], [SENATE, EscapingTest::DOC]],
                       files: "index.html", site_data: { "most_viewed" => most_viewed })
    pages.fetch("/index.html")
  end

  def section(html)
    html[%r{<section aria-labelledby="viewed-h".*?</section>}m]
  end

  def test_lists_vote_pages_most_viewed_first_with_their_views
    s = section(home({ "days" => 7, "min_views" => 10, "votes" => [
      { "path" => "/votes/119/senate/1/2/", "views" => 1234 },
      { "path" => "/votes/119/house/9/9/", "views" => 50 }, # no such vote: left out
      { "path" => "/votes/119/house/1/1/", "views" => 12 }
    ] }))
    refute_nil s
    assert_includes s, '<h3 id="viewed-h" class="module-h">Most viewed votes</h3>'
    assert_includes s, "Past 7 days"
    assert_includes s, "for votes with at least 10."
    assert_includes s, 'data-chamber="senate house"'
    assert_equal ["/votes/119/senate/1/2/", "/votes/119/house/1/1/"], s.scan(/class="headline-link" href="([^"]+)"/).flatten
    # The count is the last part of each row's small detail line, visible as text.
    assert_equal ["1,234 views", "12 views"], s.scan(%r{ · ([^<·]*views?)</span>}).flatten
    refute_includes s, 'class="fig-sm"'
    # The title comes from the vote, escaped like the other home lists.
    assert_includes s, "&quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office"
    refute_includes s, "<kk>"
  end

  def test_one_view_is_singular_and_rows_after_the_third_start_hidden
    votes = 4.times.map { |i| { "path" => "/votes/119/house/1/1/", "views" => i == 3 ? 1 : 20 } }
    s = section(home({ "days" => 7, "min_views" => 1, "votes" => votes }))
    rows = s.scan(/<li class="against-item viewed-item"[^>]*>/)
    assert_equal 4, rows.size
    assert_equal [false, false, false, true], rows.map { |r| r.include?(" hidden") }
    assert_equal ["20 views", "20 views", "20 views", "1 view"], s.scan(%r{ · ([^<·]*views?)</span>}).flatten
    assert_includes s, 'data-limit="3"'
  end

  def test_left_out_without_the_file_or_any_matching_vote
    [nil, { "days" => 7, "min_views" => 10, "votes" => [] },
     { "days" => 7, "min_views" => 10, "votes" => [{ "path" => "/votes/119/house/9/9/", "views" => 50 }] }].each do |data|
      html = home(data)
      assert_includes html, 'id="close-h"', "the home page's other lists are still there"
      assert_nil section(html), data.inspect
      refute_includes html, "Most viewed"
    end
  end
end
