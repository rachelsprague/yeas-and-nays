# Tests for _plugins/yan_data.rb: layout. Run all with `make sitetest`.

require_relative "yan_data_helper"

# The masthead, footer and analytics tag that every page shares.
class LayoutTest < Minitest::Test
  include SiteBuild

  def build
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  # Pages kept out of the sitemap, the search index and search engines.
  UNLISTED = %w[/404.html /board/index.html].freeze
  # Pages built with `bare: true`: no masthead, footer or back-to-top link.
  BARE = %w[/board/index.html].freeze

  # The main nav item each page marks as current (nil: none).
  CURRENT = {
    "/index.html" => "/votes/", "/votes/index.html" => "/votes/", "/votes/119/house/1/1/index.html" => "/votes/",
    "/members/index.html" => "/members/", "/members/Z000001/index.html" => "/members/", "/find/index.html" => "/members/",
    "/committees/index.html" => "/members/", "/members/report-cards/index.html" => "/members/",
    "/schedule/index.html" => "/schedule/", "/watch/index.html" => "/schedule/",
    "/notes/index.html" => "/schedule/", "/about/index.html" => nil, "/privacy/index.html" => nil,
    "/activity/index.html" => "/explore/", "/keep-up/index.html" => nil,
    "/votes/senate-no-roll-call/index.html" => "/votes/", "/votes/laws/index.html" => "/votes/",
    "/votes/parties/index.html" => "/votes/", "/trends/index.html" => "/explore/",
    "/policy-areas/index.html" => "/explore/", "/explore/index.html" => "/explore/", "/bills/index.html" => "/explore/",
    "/supreme-court/index.html" => "/explore/", "/how/index.html" => "/how/", "/how/bills/index.html" => "/how/",
    "/how/dictionary/index.html" => "/how/"
  }.freeze
  # Whole sections that mark one nav item, for pages CURRENT doesn't name.
  SECTIONS = { "/how/" => "/how/", "/committees/" => "/members/", "/policy-areas/" => "/explore/" }.freeze

  def current_nav(path)
    CURRENT.fetch(path) { SECTIONS.find { |prefix, _| path.start_with?(prefix) }&.last }
  end

  # The top bar's links, then the More menu's, in order.
  TOP_LINKS = %w[/votes/ /members/ /schedule/ /how/ /explore/].freeze
  MORE_LINKS = %w[/find/ /committees/ /watch/ /board/ /keep-up/ /data/ /whats-new/ /about/].freeze

  # The More link a page marks current: the one its path starts with.
  def current_more(path)
    MORE_LINKS.find { |href| path.start_with?(href) }
  end

  # More itself is underlined on a page under one of its links that no
  # top-bar section claims (Find your members stays under Members).
  def more_underlined?(path)
    !current_more(path).nil? && current_nav(path).nil?
  end

  def test_masthead_and_footer_link_to_the_schedule_and_explore_and_mark_the_current_page
    pages = build
    assert_empty CURRENT.keys - pages.keys
    pages.except(*BARE).each do |path, html|
      nav = html[%r{<nav class="mainnav" aria-label="Main">(.*?)</nav>}m, 1]
      refute_nil nav, "#{path}: no main nav"
      top, more = nav.split(/<details class="moremenu"/, 2)
      refute_nil more, "#{path}: no More menu"
      assert_equal TOP_LINKS, top.scan(/<a href="([^"]+)"/).flatten, path
      assert_equal MORE_LINKS, more.scan(/<a href="([^"]+)"/).flatten, path
      assert_equal [current_nav(path)].compact, top.scan(/<a href="([^"]+)" aria-current="page">/).flatten, path
      assert_equal [current_more(path)].compact, more.scan(/<a href="([^"]+)" aria-current="page">/).flatten, path
      assert_equal more_underlined?(path), more.include?('<summary class="current">'), "#{path}: More underlined"
      assert_includes html[%r{<footer.*</footer>}m].to_s, '<a href="/schedule/">Schedule</a>', path
      assert_includes html[%r{<footer.*</footer>}m].to_s, '<a href="/explore/">All Explore pages</a>', path
    end
  end

  # /keep-up/ shows a picture of each board screen it links, from
  # scripts/board_screenshots.py, with its size, alt text and the date taken.
  def test_keep_up_shows_a_picture_of_each_board_screen
    html = build.fetch("/keep-up/index.html")
    screens = html.scan(%r{<dt><a href="/board/\?screen=(\w+)">}).flatten
    assert_equal %w[today votes floor week recent house], screens
    # A gallery: one card per screen, holding its name, description and picture.
    cards = html.scan(%r{<div class="shot-card">(.*?)</dd></div>}m).flatten
    assert_equal screens, cards.map { |c| c[%r{\A<dt><a href="/board/\?screen=(\w+)">}, 1] }
    cards.each { |c| assert_equal 1, c.scan('<img class="board-shot"').size, c }
    imgs = html.scan(/<img class="board-shot"[^>]*>/)
    assert_equal screens.map { |s| "/assets/img/board/#{s}.webp" }, imgs.map { |i| i[/src="([^"]+)"/, 1] }
    imgs.each do |img|
      assert_includes img, 'width="1200" height="675" loading="lazy"', img
      assert_match(/alt="The [^"]+ screen: [^"]+"/, img)
      path = File.join(SiteBuild::SOURCE, img[/src="([^"]+)"/, 1])
      assert File.exist?(path), path
      assert_operator File.size(path), :<, 100_000, path
    end
    taken = YAML.safe_load_file(File.join(SiteBuild::SOURCE, "_data/board_screenshots.yml"), permitted_classes: [Date])["taken"]
    assert_includes html, "Pictures of each screen, taken #{Yan::Filters.ap_date(taken)}."
  end

  # The home page's last block links the board and /keep-up/. It's not a
  # data-row, so the chamber tabs never hide it.
  def test_home_links_keep_up_and_the_board
    html = build.fetch("/index.html")
    block = html[%r{<section class="board-block".*?</section>}m]
    refute_nil block
    assert_includes block, '<a class="more" href="/board/">Open the board →</a>'
    assert_includes block, '<a class="more" href="/keep-up/">Keep up with votes →</a>'
    refute_includes block.downcase, "live"
    refute_includes block, "data-row"
  end

  # The home page's groups, in order, each named by its heading (the first is
  # the page's h1), and only the one of filtered modules can be hidden whole.
  def test_home_groups_in_order_each_named_by_its_heading
    html = build.fetch("/index.html")
    groups = html.scan(%r{<section class="([^"]*\bgroup\b[^"]*)" aria-labelledby="([^"]+)"})
    assert_equal %w[latest-h closer-h new-h around-h], groups.map(&:last)
    assert_equal ["group", "group only-modules", "new-here group", "group"], groups.map(&:first)
    groups.each { |_, id| assert_match %r{<h[12] id="#{id}" class="group-h">}, html }
    assert_equal 1, html.scan("<h1").size
    assert_includes html, '<h1 id="latest-h" class="group-h">Latest recorded votes</h1>'
  end

  # Calls to action: four links into the site, before Explore, each to a built page.
  def test_home_calls_to_action_link_built_pages
    pages = build
    html = pages.fetch("/index.html")
    ctas = html[%r{<ul class="ctas">.*?</ul>}m]
    refute_nil ctas
    assert_operator html.index(ctas), :<, html.index('aria-labelledby="explore-h"')
    hrefs = ctas.scan(/<a href="([^"]+)">/).flatten
    assert_equal %w[/find/ /votes/ /schedule/ /how/], hrefs
    hrefs.each { |h| refute_nil pages["#{h}index.html"], h }
    assert_equal 4, ctas.scan('<span class="cta-h">').size
  end

  # Common questions: one <details> per entry of _data/common_questions.yml,
  # under the Start here list; each links a built page (and section), and a
  # procedure entry shows that procedures.yml definition word for word.
  def test_home_common_questions_link_built_pages_and_reuse_procedure_definitions
    pages = build
    html = pages.fetch("/index.html")
    entries = YAML.safe_load_file(File.join(SOURCE, "_data", "common_questions.yml"))
    faq = html[%r{<div class="faq">.*?</div>}m]
    refute_nil faq
    assert_operator html.index('<ol class="ruled thin">'), :<, html.index(faq)
    assert_equal entries.size, faq.scan('<details class="faq-item">').size
    procedures = YAML.safe_load_file(File.join(SOURCE, "_data", "procedures.yml"))["questions"]
    entries.each do |e|
      item = faq[%r{<summary>#{Regexp.escape(CGI.escapeHTML(e["question"]))}</summary>.*?</details>}m]
      refute_nil item, e["question"]
      answer = e["procedure"] ? procedures.find { |p| p["key"] == e["procedure"] }.fetch("definition") : e.fetch("answer")
      assert_includes item, CGI.escapeHTML(answer), e["question"]
      assert_includes item, %(<a href="#{e["url"]}">#{CGI.escapeHTML(e["link"])} →</a>)
      path, id = e["url"].split("#")
      target = pages["#{path}index.html"]
      refute_nil target, e["url"]
      assert_includes target, %(id="#{id}"), e["url"] if id
    end
  end

  # The find row comes first, ahead of <main>, so the chamber tabs never hide
  # it; "New to roll calls?" lists the /how/ hub's Start here pages in order,
  # and Explore lists its votes and bills pages, each by its own title.
  def test_home_blocks_link_find_start_here_and_explore
    html = build.fetch("/index.html")
    assert_operator html.index('<div class="wrap findrow">'), :<, html.index('<main id="main"')
    start = html[%r{<section class="new-here group".*?</section>}m]
    hrefs = start.scan(%r{<li><a href="([^"]+)">}).flatten
    assert_equal %w[/how/bills/ /how/voting/ /how/house-and-senate/ /how/dictionary/], hrefs
    refute_match %r{<li><a href="[^"]*"></a>}, start
    # The same pages, in the same order, as the /how/ hub's Start here list.
    hub = build.fetch("/how/index.html")[%r{<section id="start">.*?</section>}m]
    refute_nil hub
    assert_equal hrefs, hub.scan(%r{<li><a href="([^"]+)">}).flatten
    assert_includes start, '<a class="more" href="/how/">How it works →</a>'
    # More recent votes shows five rows; the closest and against-majority
    # lists three each.
    assert_includes html[%r{<section aria-labelledby="more-h">.*?</section>}m], '<ul class="ruled" data-limit="5">'
    assert_includes html[%r{<section aria-labelledby="close-h".*?</section>}m], '<ul class="ruled" data-limit="3">'
    assert_includes html[%r{<section aria-labelledby="against-h".*?</section>}m], '<ul class="ruled" data-limit="3">'
    explore = html[%r{<section aria-labelledby="explore-h">.*?</section>}m]
    assert_equal %w[/activity/ /policy-areas/ /bills/ /votes/laws/], explore.scan(%r{<li><a href="([^"]+)">}).flatten
    refute_match %r{<li><a href="[^"]+"></a>}, explore
    refute_includes html, "Roll calls by policy area"
    refute_includes html, "Who leads each chamber"
  end

  # The bare board has no masthead or footer: its name links home and its
  # address links /keep-up/, which explains it.
  def test_board_top_bar_links_home_and_keep_up
    top = build.fetch("/board/index.html")[%r{<header class="board-top">.*?</header>}m]
    assert_includes top, '<a class="board-name" href="/">'
    assert_includes top, '<a class="kicker board-site" href="/keep-up/" aria-label="yeasandnaysdata.com: about this board">yeasandnaysdata.com</a>'
  end

  # The footer's groups follow the main nav's sections, then About, each with
  # a few links: the hubs list the rest.
  def test_footer_groups
    footer = build.fetch("/index.html")[%r{<footer.*</footer>}m]
    assert_equal ["What's happening", "Your members", "How it works", "Explore", "About"],
                 footer.scan(%r{<p class="kicker" id="foot-\w+">([^<]+)</p>}).flatten
    links = ->(id) { footer[%r{<ul aria-labelledby="foot-#{id}">.*?</ul>}m].scan(/href="([^"]+)"/).flatten }
    assert_equal %w[/votes/ /schedule/ /watch/ /board/ /keep-up/], links.("happening")
    assert_equal %w[/find/ /members/ /committees/], links.("members")
    assert_equal %w[/how/ /how/bills/ /how/voting/ /how/house-and-senate/ /how/dictionary/], links.("how")
    assert_equal %w[/explore/ /data/], links.("explore")
    assert_equal %w[/about/ /whats-new/ /corrections/ /privacy/ /support/], links.("about").grep(%r{\A/})
  end

  # The /how/ and /explore/ hubs link each page under them with that page's
  # own title and description; every explainer is on /how/.
  def test_hubs_list_their_pages
    pages = build
    hub = ->(path) { pages.fetch(path)[%r{<div class="prose">.*</div>}m].scan(%r{<li><a href="([^"]+)">([^<]+)</a>\s*<p>([^<]*)</p></li>}) }
    how = hub.("/how/index.html")
    assert_equal %w[/how/bills/ /how/voting/ /how/house-and-senate/ /how/dictionary/], how.first(4).map(&:first)
    # The topics are grouped, and "On this page" lists each group.
    toc = pages.fetch("/how/index.html")[%r{<nav class="toc.*?</nav>}m].scan(/href="#([^"]+)"/).flatten
    assert_equal [], %w[start congress-meets procedure members money videos] - toc
    # The dictionary's term pages (/how/dictionary/{key}/) are listed on the dictionary, not here.
    explainers = pages.keys.grep(%r{\A/how/[^/]+/index\.html\z}).map { |path| path.delete_suffix("index.html") }
    assert_equal explainers.sort, how.map(&:first).sort
    assert_equal %w[/activity/ /votes/parties/ /trends/ /policy-areas/ /bills/ /votes/laws/ /supreme-court/ /data/], hub.("/explore/index.html").map(&:first)
    (how + hub.("/explore/index.html")).each do |url, title, description|
      page = pages.fetch("#{url}index.html")
      assert_includes page, "<title>#{title}", url
      refute_empty description.strip, url
    end
  end

  # The What's new entries (_data/whats_new/, one hand-kept file each), by
  # file name.
  def whats_new_entries
    Dir.glob(File.join(SOURCE, "_data", "whats_new", "*.yml")).to_h do |path|
      [File.basename(path, ".yml"), YAML.safe_load_file(path, permitted_classes: [Date])]
    end
  end

  # Each file holds one entry with the fields the pages show, and nothing
  # else (a stray key is likely a typo, such as `oder:`).
  def test_whats_new_files_each_hold_one_entry
    entries = whats_new_entries
    refute_empty entries
    entries.each do |name, e|
      assert_kind_of Hash, e, name
      assert_equal [], %w[date title text href cta] - e.keys, name
      assert_equal [], e.keys - %w[date order title text href cta], name
    end
  end

  # Each What's new entry links a page this site builds, by a path on this
  # site.
  def test_whats_new_links_resolve
    pages = build
    entries = whats_new_entries.values
    refute_empty entries
    entries.each do |e|
      assert_match %r{\A/}, e["href"], e["title"]
      path, id = e["href"].split("#")
      html = pages["#{path}index.html"]
      refute_nil html, e["href"]
      assert_includes html, %(id="#{id}"), e["href"] if id
    end
  end

  # Each entry carries the day it went live, never a later date to move it up
  # the list: entries from the same day are placed by their order field instead.
  def test_whats_new_has_no_future_dates
    entries = whats_new_entries.values
    # Eastern daylight time, so an entry dated today in Eastern always passes.
    today = Time.now.getlocal("-04:00").to_date
    entries.each { |e| assert_operator e["date"], :<=, today, e["title"] }
  end

  # Every footer link leads to a built page (and section). New explainers go
  # on the /how/ hub (test_hubs_list_their_pages), not the footer.
  def test_footer_links_resolve
    pages = build
    footer = pages.fetch("/index.html")[%r{<footer.*</footer>}m]
    links = footer.scan(/href="(\/[^"]*)"/).flatten
    refute_empty links
    links.each do |link|
      path, id = link.split("#")
      html = pages["#{path}index.html"]
      refute_nil html, link
      assert_includes html, %(id="#{id}"), link if id
    end
    assert_equal footer.scan(/aria-labelledby="([^"]+)"/), footer.scan(/ id="([^"]+)"/)
  end

  # Site search (Pagefind) indexes each page's content under a "Show" label,
  # leaves out the home and search pages, and skips the lists that would match
  # every query. Every page but /search/ and the 404 page (which have their
  # own) and the bare status board has the masthead search box.
  def test_search_index_labels_pages_and_skips_long_lists
    pages = build
    body = ->(path) { pages.fetch(path)[%r{<div data-pagefind-body[^>]*>(.*)</div>\s*<footer}m, 1] }
    {
      "/votes/119/house/1/1/index.html" => "Votes", "/members/Z000001/index.html" => "Members",
      "/how/bills/index.html" => "How it works", "/about/index.html" => "About this site",
      "/votes/index.html" => "Other pages"
    }.each { |path, label| assert_includes body.(path).to_s, %(data-pagefind-filter="Show:#{label}"), path }
    (%w[/index.html /search/index.html] + UNLISTED).each { |path| refute_includes pages.fetch(path), "data-pagefind-body", path }

    vote = body.("/votes/119/house/1/1/index.html")
    assert_includes vote, %(aria-labelledby="roll-h" data-filter-scope data-pagefind-ignore>)
    # Tally and By party stay out of the index; the heading above them is indexed.
    assert_includes vote, %(<section class="tally" aria-labelledby="tally-h" data-pagefind-ignore>)
    assert_includes vote, %(<section class="tally by-party" aria-labelledby="party-h" data-pagefind-ignore>)
    assert_includes vote, %(<section class="vote-head">\n    <a class="back")
    # The result title, escaped once (the measure title holds " < > ' &).
    assert_includes vote, 'data-title="On Passage: A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office (House, Jan. 3, 2025)"'
    assert_includes body.("/members/Z000001/index.html"), %(aria-labelledby="activity-h" class="activity" style="display: flex; flex-direction: column; gap: 12px" data-activity data-shown="4" data-pagefind-ignore>)

    pages.each do |path, html|
      has_box = html.include?(%(<form class="sitesearch" action="/search/" method="get" role="search">\n      <label for="site-q"))
      assert_equal !(%w[/search/index.html /404.html] + BARE).include?(path), has_box, path
      # On phones the box gives way to an icon linking to /search/, so the two come together.
      assert_equal has_box, html.include?(%(<a class="searchlink" href="/search/" aria-label="Search the site">)), path
      # The date's phone copy under the wordmark is on every page with a masthead.
      assert_equal !BARE.include?(path), html.include?(%(<span class="dateline mastdate">)), path
    end
  end

  # Explainers and other pages weigh 4 in search results, so they outrank the
  # many votes using the same terms; votes and members keep the default weight.
  def test_search_weight_favors_explainers_over_votes_and_members
    pages = build
    weighted = ->(path) { pages.fetch(path).include?('data-pagefind-weight="4"') }
    %w[/how/bills/index.html /about/index.html /votes/index.html].each { |path| assert weighted.(path), path }
    %w[/votes/119/house/1/1/index.html /members/Z000001/index.html].each { |path| refute weighted.(path), path }
  end

  # A Senate vote with no measure title is named by its vote title in the search
  # result title, after the question.
  def test_a_senate_vote_title_is_in_the_search_title
    senator = EscapingTest::MEMBER.merge("bioguide_id" => "S000001", "chamber" => "senate", "district" => nil)
    vote = EscapingTest::VOTE.merge("vote_id" => "s119-1-0007", "chamber" => "senate", "roll_number" => 7,
                                    "question" => "On the Nomination", "bill_type" => nil, "measure_title" => nil,
                                    "congress_gov_url" => nil, "vote_title" => "Nomination of Pat <Doe> & Co")
    page = build_site([senator], [[vote, EscapingTest::DOC]]).fetch("/votes/119/senate/1/7/index.html")
    assert_includes page, 'data-title="On the Nomination: Nomination of Pat &lt;Doe&gt; &amp; Co (Senate, Jan. 3, 2025)"'
  end

  # The "Show" label a page sets in front matter is escaped in the filter attribute.
  def test_the_show_label_is_escaped
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       pages: [["how", "labeled.html", { "layout" => "default", "search_type" => %q(A "B" <c> & d) }]])
    assert_includes pages.fetch("/how/labeled.html"), 'data-pagefind-filter="Show:A &quot;B&quot; &lt;c&gt; &amp; d"'
  end

  # The npm files (Pagefind's pin and its packages) are not published.
  def test_npm_files_are_not_in_the_built_site
    files = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "*.json")
    assert_empty files.keys.grep(/package(-lock)?\.json\z|node_modules/)
  end

  # Link cards: every page has Open Graph tags and the brand card image; a
  # vote page's card leads with its official title (escaped once) and its
  # description gives the chamber, roll call, date, result and tally.
  def test_link_card_tags
    pages = build
    meta = ->(html, prop) { html[/<meta (?:property|name)="#{Regexp.escape(prop)}" content="([^"]*)">/, 1] }
    pages.each do |path, html|
      next unless html.include?("<head>")

      assert_equal "https://yeasandnaysdata.com/assets/brand/social/og-card-1200x630.png", meta.(html, "og:image"), path
      assert_equal "summary_large_image", meta.(html, "twitter:card"), path
      # The canonical link is the same absolute URL as og:url.
      assert_equal meta.(html, "og:url"), html[/<link rel="canonical" href="([^"]*)">/, 1], path
      refute_nil meta.(html, "og:title"), path
      assert_equal meta.(html, "description"), meta.(html, "og:description"), path
    end
    assert File.exist?(File.join(SOURCE, "assets/brand/social/og-card-1200x630.png"))

    vote = pages.fetch("/votes/119/house/1/1/index.html")
    assert_equal "A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office", meta.(vote, "og:title")
    assert_equal "House roll call 1, Jan. 3, 2025. Passage: Passed, 0 Yea · 1 Nay.", meta.(vote, "og:description")
    assert_equal "https://yeasandnaysdata.com/votes/119/house/1/1/", meta.(vote, "og:url")
    assert_equal "About", meta.(pages.fetch("/about/index.html"), "og:title")
    assert_equal "Methodology", meta.(pages.fetch("/about/methodology/index.html"), "og:title")
    assert_equal "Every recorded vote in the U.S. House and Senate, from the official record.",
                 meta.(pages.fetch("/index.html"), "og:description")
  end

  # With no measure title the card falls back as the heading does: the
  # Senate's vote title, then the question.
  def test_link_card_title_falls_back_like_the_heading
    base = EscapingTest::VOTE.merge("measure_title" => nil, "bill_type" => nil, "congress_gov_url" => nil)
    votes = [base.merge("vote_title" => "A joint resolution providing for a vote"),
             base.merge("vote_id" => "h119-1-0002", "roll_number" => 2, "vote_title" => "")]
    pages = build_site([EscapingTest::MEMBER], votes.map { |v| [v, EscapingTest::DOC] })
    og = ->(roll) { pages.fetch("/votes/119/house/1/#{roll}/index.html")[/<meta property="og:title" content="([^"]*)">/, 1] }
    assert_equal "A joint resolution providing for a vote", og.(1)
    assert_equal "On Passage", og.(2)
  end

  # A blank or whitespace-only title falls through to the next one, in the
  # heading, vote lists, the link card and the search title alike; a question that is the
  # title but for whitespace is named once in the search title, not "Q: Q".
  def test_whitespace_titles_fall_back_and_the_question_is_not_repeated
    base = EscapingTest::VOTE.merge("measure_title" => nil, "bill_type" => nil, "congress_gov_url" => nil)
    votes = [base.merge("measure_title" => "  ", "vote_title" => " A joint resolution providing for a vote\n"),
             base.merge("vote_id" => "h119-1-0002", "roll_number" => 2, "measure_title" => " ", "vote_title" => "\t",
                        "question" => "On Passage ")]
    pages = build_site([EscapingTest::MEMBER], votes.map { |v| [v, EscapingTest::DOC] })
    page = ->(roll) { pages.fetch("/votes/119/house/1/#{roll}/index.html") }
    h1 = ->(roll) { page.(roll)[%r{<h1 class="vote-h">(.*?)</h1>}m, 1] }
    og = ->(roll) { page.(roll)[/<meta property="og:title" content="([^"]*)">/, 1] }
    search = ->(roll) { page.(roll)[/data-title="([^"]*)"/, 1] }

    assert_equal "A joint resolution providing for a vote", h1.(1)
    assert_equal "A joint resolution providing for a vote", og.(1)
    assert_equal "On Passage: A joint resolution providing for a vote (House, Jan. 3, 2025)", search.(1)
    assert_equal "On Passage", h1.(2)
    assert_equal "On Passage", og.(2)
    assert_equal "On Passage (House, Jan. 3, 2025)", search.(2)
    list = pages.fetch("/votes/index.html")
    assert_includes list, %(<span class="t">A joint resolution providing for a vote</span>)
    assert_includes list, %(<span class="t">On Passage</span>)
  end

  # The search page keeps its fallback text until Pagefind's UI is built, so
  # a missing index or a failed constructor never leaves the area blank.
  def test_search_fallback_is_removed_only_after_the_ui_is_built
    html = build.fetch("/search/index.html")
    assert_match(%r{<div id="search" class="sitesearch-results">\s*<p class="soft" data-search-fallback>.*?<a class="link" href="/votes/">}m, html)
    built = html.index("new PagefindUI(")
    removed = html.index(%(document.querySelector("[data-search-fallback]").remove()))
    assert built && removed && built < removed, "fallback removed before new PagefindUI"
    assert_operator html.index(%(if (typeof PagefindUI === "undefined") return;)), :<, built
  end

  # A vote with a card from `yan cards` points og:image at it, with the title
  # and description as alt text; a vote without one keeps the brand card.
  def test_link_card_image_per_vote
    other = EscapingTest::VOTE.merge("vote_id" => "h119-1-0002", "roll_number" => 2)
    Dir.mktmpdir("cards", File.join(SOURCE, "assets")) do |dir|
      File.write(File.join(dir, "h119-1-0001.png"), "png")
      cards = "assets/#{File.basename(dir)}"
      pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC], [other, EscapingTest::DOC]],
                         cards: cards)
      meta = ->(roll, prop) { pages.fetch("/votes/119/house/1/#{roll}/index.html")[/<meta property="#{prop}" content="([^"]*)">/, 1] }
      assert_equal "https://yeasandnaysdata.com/#{cards}/h119-1-0001.png", meta.(1, "og:image")
      assert_equal "A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office: " \
                   "House roll call 1, Jan. 3, 2025. Passage: Passed, 0 Yea · 1 Nay.", meta.(1, "og:image:alt")
      assert_equal "https://yeasandnaysdata.com/assets/brand/social/og-card-1200x630.png", meta.(2, "og:image")
      assert_equal "Yeas &amp; Nays: Recorded votes from the House and Senate.", meta.(2, "og:image:alt")
    end
  end

  # Present and Not Voting are left out of a vote's description when zero;
  # a Speaker election lists its candidates; a Vice President's tie-break is
  # named as in bot posts.
  def test_vote_description_tally
    view = ->(vote, tally) { { "vote" => EscapingTest::VOTE.merge(vote), "tally" => tally } }
    yn = [{ "label" => "Yea", "count" => 211, "mark" => "yea" }, { "label" => "Nay", "count" => 204, "mark" => "nay" },
          { "label" => "Present", "count" => 0, "mark" => "present" }, { "label" => "Not Voting", "count" => 18, "mark" => "nv" }]
    assert_equal "Senate roll call 257, Nov. 9, 2026. Nomination Confirmed, 211 Yea · 204 Nay · 18 Not Voting.",
                 Yan.vote_description(view.({ "chamber" => "senate", "roll_number" => 257, "vote_date" => "2026-11-09",
                                              "result_label" => "Nomination Confirmed" }, yn))
    # The vote's own words; Aye and No show even at zero, Present when nonzero.
    aye_no = [{ "label" => "Aye", "count" => 400, "mark" => "yea" }, { "label" => "No", "count" => 0, "mark" => "nay" },
              { "label" => "Present", "count" => 1, "mark" => "present" }, { "label" => "Not Voting", "count" => 0, "mark" => "nv" }]
    assert_equal "House roll call 1, Jan. 3, 2025. Passage: Passed, 400 Aye · 0 No · 1 Present.",
                 Yan.vote_description(view.({ "result_label" => "Passage: Passed" }, aye_no))
    speaker = [{ "label" => "Johnson", "count" => 216 }, { "label" => "Jeffries", "count" => 215 },
               { "label" => "Present", "count" => 0, "mark" => "present" }, { "label" => "Not Voting", "count" => 1, "mark" => "nv" }]
    assert_equal "House roll call 2, Jan. 3, 2025. Most votes: Mike Johnson (R-LA-4), 216 Johnson · 215 Jeffries · 1 Not Voting.",
                 Yan.vote_description(view.({ "roll_number" => 2, "result_label" => "Most votes: Mike Johnson (R-LA-4)" }, speaker))
    tie = [{ "label" => "Yea", "count" => 50, "mark" => "yea" }, { "label" => "Nay", "count" => 50, "mark" => "nay" }]
    assert_equal "Senate roll call 372, July 1, 2025. Bill Passed, 50 Yea · 50 Nay · Vice President voted Yea to break the tie.",
                 Yan.vote_description(view.({ "chamber" => "senate", "roll_number" => 372, "vote_date" => "2025-07-01",
                                              "result_label" => "Bill Passed", "tie_breaker_by" => "Vice President of the United States",
                                              "tie_breaker_vote" => "Yea" }, tie))
    # Both fields or no tie-break, as on the vote page.
    assert_equal "House roll call 1, Jan. 3, 2025. Bill Passed, 50 Yea · 50 Nay.",
                 Yan.vote_description(view.({ "result_label" => "Bill Passed", "tie_breaker_by" => "Vice President of the United States",
                                              "tie_breaker_vote" => nil }, tie))
  end

  # GitHub Pages serves /404.html for a missing address at any depth, so its
  # links and assets are root-relative. It's kept out of search engines and
  # the search index, and offers a search box and the main sections.
  def test_404_page
    pages = build
    html = pages.fetch("/404.html")
    assert_includes html, "<title>Page not found · Yeas & Nays</title>"
    assert_includes html, '<meta name="robots" content="noindex">'
    pages.each { |path, page| assert_equal UNLISTED.include?(path), page.include?('name="robots"'), path }
    refute_includes html, "data-pagefind-body"
    assert_match(%r{<form class="sitesearch inpage" action="/search/" method="get" role="search">.*?name="q"}m, html)
    hrefs = html.scan(/(?:href|src|srcset|action)="([^"]*)"/).flatten
    assert_empty hrefs.reject { |u| u.start_with?("/", "#", "https://") }
    %w[/ /votes/ /members/ /find/ /how/bills/ /how/expulsion/ /about/].each do |url|
      assert_includes hrefs, url
    end
    # Explainers only: the dictionary's term pages are also "How it works" pages.
    assert pages.key?("/how/dictionary/cloture/index.html"), "the build has term pages"
    assert_empty hrefs.grep(%r{\A/how/dictionary/[^/]+/})
  end

  # The status board: bare (no masthead, footer or back-to-top link), its own
  # stylesheet, its screens in order, and linked from About.
  def test_status_board_page
    pages = build
    html = pages.fetch("/board/index.html")
    assert_includes html, "<title>Status board · Yeas & Nays</title>"
    refute_includes html, 'class="mainnav"'
    refute_includes html, "<footer"
    refute_includes html, "data-totop"
    assert_includes html, '<link rel="stylesheet" href="/assets/css/board.css">'
    pages.except("/board/index.html").each { |path, page| refute_includes page, "board.css", path }
    assert_equal %w[today votes floor week recent house], html.scan(/data-screen="([^"]+)"/).flatten
    # board.js reads the screens before vote-map.js draws into them; no map's own scripts or zoom.
    assert_equal %w[live-floor.js board.js vote-map.js], html.scan(%r{<script src="/assets/js/([^"]+)" defer></script>}).flatten.last(3)
    refute_includes html, "map-zoom.js"
    assert_includes html, '<span class="kicker muted nums board-count" data-board-count aria-hidden="true"></span>'
    assert_includes html, '<span class="board-dots" data-board-dots aria-hidden="true"></span>'
    assert_match %r{<span class="kicker muted nums board-updated" data-board-updated>Updated [^<]+ ET, [^<]+</span>}, html
    # The fixture's one vote is a House vote: it leads the votes screen and the
    # recent list; with no floor schedule, each chamber says so.
    title = "A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office"
    # It's also a vote the bot posts, so it has the House breakdown screen.
    assert_equal 2, html.scan(%r{<h3 class="board-title"><a class="headline-link" href="/votes/119/house/1/1/">#{Regexp.escape(title)}</a></h3>}).size
    # One h1 for the page; each screen's heading is an h2.
    assert_equal ['<h1 class="visually-hidden">Status board</h1>'], html.scan(%r{<h1[^>]*>.*?</h1>})
    assert_equal 6, html.scan('<h2 id="b-').size
    assert_equal 1, html.scan('class="vote-item"').size
    assert_includes html, "No cloture motions on file."
    assert_includes html, "No items listed on the House floor schedule."
    # With no floor status, the Today screen says so for each chamber.
    today = html[%r{<section class="board-screen" data-screen="today".*?</section>}m]
    assert_equal 2, today.scan('<p class="board-session soft">No session time on file.</p>').size
  end

  # The board with a floor schedule, both chambers' live lines and a Senate
  # vote: each chamber leads the votes screen, the floor screen lists up to
  # four items per chamber with the House schedule's heading, and the week
  # figure says "roll call" for one and "roll calls" for more.
  def test_status_board_with_both_chambers_and_a_schedule
    senator = EscapingTest::MEMBER.merge("bioguide_id" => "S000001", "chamber" => "senate", "district" => nil)
    house = EscapingTest::VOTE.merge("vote_date" => "2026-11-09")
    senate = ->(roll, date) do
      EscapingTest::VOTE.merge("vote_id" => format("s119-2-%04d", roll), "chamber" => "senate", "session" => 2,
                               "roll_number" => roll, "vote_date" => date, "question" => "On the Nomination",
                               "result" => "Confirmed", "bill_type" => nil, "measure_title" => nil,
                               "congress_gov_url" => nil, "vote_title" => "Nomination of Pat Doe #{roll}")
    end
    doc = EscapingTest::DOC.merge("positions" => { "S000001" => "Nay" },
                                  "against_party_majority" => [{ "bioguide_id" => "S000001", "position" => "Nay" }])
    items = (1..5).map do |n|
      { "chamber" => "house", "item_id" => "h#{n}", "week_date" => "2026-11-09",
        "category" => "Items that may be considered under suspension of the rules", "question" => nil,
        "measure_number" => "H.R. #{n}", "bill_type" => nil, "measure_label" => "H.R. #{n}", "title" => "House item #{n}",
        "amends" => nil, "congress_gov_url" => nil, "vote_id" => nil }
    end
    # The fifth was decided by voice vote on the build date.
    items[4].merge!("decided_question" => "On motion to suspend the rules and pass the bill",
                    "decided_outcome" => "Agreed to by voice vote", "decided_date" => "2026-11-13")
    items +=
            [{ "chamber" => "senate", "item_id" => "s1", "filed_date" => "2026-11-12", "question" => "On the Cloture Motion",
               "measure_number" => nil, "bill_type" => nil, "measure_label" => "PN1272-3", "title" => "A nomination",
               "amends" => nil, "congress_gov_url" => nil, "vote_id" => nil }]
    status = { "senate" => { "convened_at" => nil, "next_convene_at" => "2026-11-16T15:00:00-05:00", "next_convene_pro_forma" => false },
               "house" => { "convened_at" => "2026-11-13T12:00:04-05:00" } }
    html = build_site([EscapingTest::MEMBER, senator],
                      # Newest first, as the export lists them.
                      [[senate.(8, "2026-11-11"), doc], [senate.(7, "2026-11-10"), doc], [house, EscapingTest::DOC]],
                      files: "board/index.html", time: "2026-11-13 12:00:00 -0500",
                      schedule: { "items" => items, "senate_next_convene_et" => "2026-11-16T15:00:00",
                                  "floor_status" => status }).fetch("/board/index.html")
    screen = ->(name) { html[%r{<section class="board-screen" data-screen="#{name}".*?</section>}m] }

    votes = screen.("votes")
    assert_equal ["/votes/119/house/1/1/", "/votes/119/senate/2/8/"],
                 votes.scan(%r{<h3 class="board-title"><a class="headline-link" href="([^"]+)">}).flatten

    floor = screen.("floor")
    assert_equal ["Senate · Convenes Monday, Nov. 16, 2026, at 3 p.m. ET", "House · Week of Nov. 9, 2026"],
                 floor.scan(%r{<h3 class="board-sub">(.*?)</h3>}).flatten
    senate_floor, house_floor = floor.split('<h3 class="board-sub">House')
    assert_equal ["A nomination"], senate_floor.scan(%r{<span class="t">(.*?)</span>}).flatten
    assert_includes senate_floor, "Cloture filed Nov. 12, 2026"
    assert_equal (1..4).map { |n| "House item #{n}" }, house_floor.scan(%r{<span class="t">(.*?)</span>}).flatten
    assert_includes house_floor, '<span class="small soft">Under suspension of the rules</span>'
    refute_includes floor, "live-line"
    refute_includes floor, "No cloture motions on file."
    refute_includes floor, "No items listed"

    # The Today screen: the build date, then each chamber's session line,
    # roll calls that day and the House items decided that day without one.
    today = screen.("today")
    assert_includes today, '<h2 id="b-today-h" class="board-h">Friday, Nov. 13, 2026</h2>'
    house_today, senate_today = today.split('<h3 class="board-sub">Senate</h3>')
    assert_includes house_today, '<p class="board-session" data-live-from="2026-11-13T12:00:04-05:00">'
    assert_includes house_today, '<span class="live-dot pulse" aria-hidden="true"></span>In session</span>'
    assert_includes house_today, '<span class="nums">Convened at noon ET</span>'
    assert_includes house_today, "Decided without a recorded vote: 1</p>"
    assert_equal ["House item 5"], house_today.scan(%r{<span class="t">(.*?)</span>}).flatten
    assert_includes house_today, "On motion to suspend the rules and pass the bill: Agreed to by voice vote, Nov. 13, 2026"
    assert_includes senate_today, '<p class="board-session" data-live-from="2026-11-16T15:00:00-05:00">'
    assert_includes senate_today, '<span class="live-dot" aria-hidden="true"></span>Scheduled session</span>'
    assert_includes senate_today, '<span class="nums">Next set to convene Monday, Nov. 16, 2026, at 3 p.m. ET</span>'
    refute_includes senate_today, "Decided without"
    assert_equal ['<span class="fig">0</span> <span class="soft">recorded votes</span>'] * 2,
                 today.scan(%r{<p class="board-fig nums">(.*?)</p>}).flatten

    # Neither chamber has a roll call on the build date, so each latest vote says since when.
    assert_equal ["No recorded House votes since Nov. 9, 2026. On Nov. 13, 2026, the House decided 1 measure on its floor schedule without a recorded vote.",
                  "No recorded Senate votes since Nov. 11, 2026."],
                 votes.scan(%r{<p class="board-quiet nums">(.*?)</p>}).flatten

    figures = screen.("week").scan(%r{<p class="board-fig nums">(.*?)</p>}).flatten
    assert_equal ['<span class="fig">1</span> <span class="soft">House roll call, week of Nov. 9, 2026</span>',
                  '<span class="fig">2</span> <span class="soft">Senate roll calls, week of Nov. 9, 2026</span>'], figures
    assert_equal 3, screen.("recent").scan('class="vote-item"').size

    # Breakdown screens, House then Senate, each with its chamber's newest
    # posted vote, and its own pattern ids for the grid and the static map.
    assert_equal %w[today votes floor week recent house senate], html.scan(/data-screen="([^"]+)"/).flatten
    { "house" => ["/votes/119/house/1/1/", "District"], "senate" => ["/votes/119/senate/2/8/", "state"] }.each do |chamber, (url, where)|
      s = screen.(chamber)
      name = chamber.capitalize
      assert_includes s, %(<h2 id="b-#{chamber}-h" class="board-h">How the #{name} voted</h2>)
      assert_equal [url], s.scan(%r{<h3 class="board-title"><a class="headline-link" href="([^"]+)">}).flatten
      assert_includes s, %(<g class="dot nay" fill="url(#hatch-#{chamber}-R)">)
      assert_includes s, %(<pattern id="hatch-#{chamber}-R")
      assert_includes s, %(data-chamber="#{chamber}" data-static>)
      assert_includes s, %(<pattern id="vmap-#{chamber}-nay")
      assert_includes s, %(<pattern id="vmap-#{chamber}-present")
      refute_includes s, "data-zoom"
      refute_includes s, "data-caption"
      refute_includes s, "<script src="
      assert_includes s, "The #{name}'s latest vote that decides a measure, the kind posted on Bluesky."
      assert_includes s, where == "state" ? "Each state is split in two" : "Each district shows its representative's vote."
    end
    assert_includes html, '<span class="kicker muted nums board-updated" data-board-updated>Updated noon ET, Nov. 13, 2026</span>'
  end

  # The board on a day with roll calls in both chambers: one breakdown screen
  # per posted vote that day, in the order taken; the policy area label only
  # on a bill with one; the Today screen counts each chamber's roll calls
  # ("1 recorded vote") and lists three decided items, then "And N more"; and
  # with a roll call on the build date there's no "since" line.
  def test_status_board_on_a_day_with_votes
    senator = EscapingTest::MEMBER.merge("bioguide_id" => "S000001", "chamber" => "senate", "district" => nil)
    house = EscapingTest::VOTE.merge("vote_date" => "2026-11-13", "policy_area" => "Government Operations & Politics",
                                     "measure_label" => "H.R. 1")
    house_doc = EscapingTest::DOC.merge("path" => { "steps" => [
      { "label" => "Introduced", "status" => "done", "date" => "2025-01-03", "anchor" => "introduced" },
      { "label" => "Passed House", "status" => "done", "date" => "2026-11-13", "anchor" => "first-chamber", "current" => true },
      { "label" => "Became law", "status" => "upcoming", "anchor" => "president" },
    ] })
    senate = ->(roll) do
      EscapingTest::VOTE.merge("vote_id" => format("s119-2-%04d", roll), "chamber" => "senate", "session" => 2,
                               "roll_number" => roll, "vote_date" => "2026-11-13", "question" => "On the Nomination",
                               "result" => "Confirmed", "bill_type" => nil, "measure_title" => nil,
                               "congress_gov_url" => nil, "vote_title" => "Nomination of Pat Doe #{roll}", "measure_label" => "PN#{roll}")
    end
    doc = EscapingTest::DOC.merge("positions" => { "S000001" => "Nay" },
                                  "against_party_majority" => [{ "bioguide_id" => "S000001", "position" => "Nay" }])
    items = (1..5).map do |n|
      { "chamber" => "house", "item_id" => "h#{n}", "week_date" => "2026-11-09",
        "category" => "Items that may be considered under suspension of the rules", "question" => nil,
        "measure_number" => "H.R. #{n}", "bill_type" => nil, "measure_label" => "H.R. #{n}", "title" => "House item #{n}",
        "amends" => nil, "congress_gov_url" => nil, "vote_id" => nil,
        "decided_question" => "On motion to suspend the rules and pass the bill",
        "decided_outcome" => "Agreed to by voice vote", "decided_date" => "2026-11-13" }
    end
    html = build_site([EscapingTest::MEMBER, senator],
                      [[senate.(8), doc], [senate.(7), doc], [house, house_doc]],
                      files: "board/index.html", time: "2026-11-13 18:00:00 -0500",
                      schedule: { "items" => items }).fetch("/board/index.html")
    screen = ->(name) { html[%r{<section class="board-screen" data-screen="#{name}".*?</section>}m] }

    assert_equal %w[today votes floor week recent house senate-7 senate], html.scan(/data-screen="([^"]+)"/).flatten
    assert_includes screen.("senate-7"), '<h2 id="b-senate-7-h" class="board-h">How the Senate voted</h2>'
    assert_includes screen.("senate-7"), "/votes/119/senate/2/7/"
    assert_includes screen.("senate-7"), %(<pattern id="vmap-senate-7-nay")
    assert_includes screen.("senate-7"), "The Senate's 1st of 2 votes on Nov. 13, 2026 that decide a measure, the kind posted on Bluesky, in the order taken."
    assert_includes screen.("senate"), "/votes/119/senate/2/8/"
    assert_includes screen.("senate"), "The Senate's 2nd of 2 votes on Nov. 13, 2026"
    assert_includes screen.("house"), "The House's vote on Nov. 13, 2026 that decides a measure, the kind posted on Bluesky."

    # The policy area, escaped, on the House bill's two screens; none on the nominations.
    area = '<span class="kicker board-area">Government Operations &amp; Politics</span>'
    assert_equal 1, screen.("votes").scan(area).size
    assert_equal 1, screen.("house").scan(area).size
    assert_equal 2, html.scan("board-area").size

    # The bill's path under the House screen's map: its own ids, "This vote" on
    # its step, no links, the source in the caption; none on the nominations,
    # which have a measure label but no path.
    path = screen.("house")[%r{<div class="board-path".*?</div>}m]
    assert_includes path, '<div class="board-path" role="group" aria-labelledby="b-house-path-h" data-pagefind-ignore>'
    assert_includes path, '<h3 id="b-house-path-h" class="board-sub">Path of H.R. 1</h3>'
    assert_match %r{<li class="step done current" aria-current="step">.*?<span class="kicker">This vote</span>\s+<span>Passed House</span>}m, path
    assert_includes path, "Nov. 13, 2026"
    refute_includes path, "<a "
    assert_includes screen.("house"), "The path is from Congress.gov's record of actions, which can trail the floor by several days.</p>"
    assert_equal 1, html.scan("board-path").size
    %w[senate senate-7].each { |s| refute_includes screen.(s), "The path is from", s }

    today = screen.("today")
    assert_equal ['<span class="fig">1</span> <span class="soft">recorded vote</span>',
                  '<span class="fig">2</span> <span class="soft">recorded votes</span>'],
                 today.scan(%r{<p class="board-fig nums">(.*?)</p>}).flatten
    assert_includes today, "Decided without a recorded vote: 5</p>"
    assert_equal (1..3).map { |n| "House item #{n}" }, today.scan(%r{<span class="t">(.*?)</span>}).flatten
    # The list's full count and its "And N more." line, for board.js to
    # recount if it drops items to fit the screen.
    assert_includes today, '<ul class="ruled" data-trim="5">'
    assert_includes today, '<p class="small muted nums" data-trim-more>And 2 more.</p>'
    refute_includes html, "board-quiet"
  end

  # Breakdown screens: each chamber's votes the bot posts on the build date,
  # oldest first, or its newest one on a day with none, skipping votes it
  # doesn't post and votes with no party grid (a Speaker election); none
  # before the export carries bot_posts. The newest keeps the chamber's name.
  def test_board_breakdowns
    now = Time.new(2026, 11, 13, 12, 0, 0, "-05:00")
    vote = ->(id, chamber, roll, date, posts = true) do
      { "vote_id" => id, "chamber" => chamber, "roll_number" => roll, "vote_date" => date, "bot_posts" => posts }
    end
    votes = [ # newest first, as the export lists them
      vote.("h4", "house", 4, "2026-11-13", false), vote.("h3", "house", 3, "2026-11-13"),
      vote.("s2", "senate", 2, "2026-11-12"), vote.("h2", "house", 2, "2026-11-13"),
      vote.("h1", "house", 1, "2026-11-12"), vote.("s1", "senate", 1, "2026-11-11")
    ]
    views = votes.to_h { |v| [v["vote_id"], { "vote" => v, "party_grid" => [{}] }] }
    shown = lambda do |vs, ws = views|
      Yan.board_breakdowns(vs, ws, now).map { |b| [b["vote"]["vote_id"], b["screen"], b["caption"]] }
    end
    on_day = ->(n) { "The House's #{n} of 2 votes on Nov. 13, 2026 that decide a measure, the kind posted on Bluesky, in the order taken." }
    assert_equal [["h2", "house-2", on_day.("1st")], ["h3", "house", on_day.("2nd")],
                  ["s2", "senate", "The Senate's latest vote that decides a measure, the kind posted on Bluesky."]], shown.(votes)
    assert_equal [["h2", "house", "The House's vote on Nov. 13, 2026 that decides a measure, the kind posted on Bluesky."]],
                 shown.(votes, views.merge("h3" => { "vote" => votes[1], "party_grid" => [] })).first(1)
    assert_equal [["h1", "house", "The House's latest vote that decides a measure, the kind posted on Bluesky."]],
                 shown.(votes.reject { |v| v["vote_date"] == "2026-11-13" }).first(1)
    assert_equal [], shown.(votes.map { |v| v.except("bot_posts") })
  end

  def test_board_breakdowns_narrow_only_the_senate_grid
    now = Time.new(2026, 11, 13, 12, 0, 0, "-05:00")
    words = { "yes" => "Yea", "no" => "Nay" }
    by_party = [{ "party" => "D", "name" => "Democrat", "yes" => 30, "no" => 0, "present" => 0, "not_voting" => 0 }]
    votes = %w[house senate].map do |c|
      { "vote_id" => c, "chamber" => c, "roll_number" => 1, "vote_date" => "2026-11-13", "bot_posts" => true }
    end
    views = votes.to_h do |v|
      [v["vote_id"], { "vote" => v, "words" => words, "by_party" => by_party, "party_grid" => Yan.party_grid(by_party, words) }]
    end
    widths = Yan.board_breakdowns(votes, views, now).to_h { |b| [b["screen"], b["party_grid"].first["width"]] }
    assert_equal({ "house" => 25 * 12 - 2, "senate" => 14 * 12 - 2 }, widths)
    assert_equal 25 * 12 - 2, views["senate"]["party_grid"].first["width"] # the vote page's own view is left as is
  end

  # A session line names its day unless it's the build date's own.
  def test_today_session
    day = Date.new(2026, 11, 30)
    line = ->(from, in_session) { { "from" => from, "label" => "Convened at 3 p.m. ET", "in_session" => in_session } }
    assert_nil Yan.today_session(nil, day)
    assert_equal({ "text" => "Convened at 3 p.m. ET", "from" => "2026-11-30T15:00:00-05:00", "in_session" => true },
                 Yan.today_session(line.("2026-11-30T15:00:00-05:00", true), day))
    scheduled = { "from" => "2026-11-30T15:00:00-05:00", "label" => "Scheduled to convene at 3 p.m. ET", "in_session" => false }
    assert_equal({ "text" => "Scheduled to convene at 3 p.m. ET", "from" => "2026-11-30T15:00:00-05:00", "in_session" => false },
                 Yan.today_session(scheduled, day))
    assert_equal "Next set to convene Tuesday, Dec. 1, 2026, at 10 a.m. ET",
                 Yan.today_session(line.("2026-12-01T10:00:00-05:00", false), day)["text"]
    assert_equal "Convened Nov. 29, 2026, at 3 p.m. ET", Yan.today_session(line.("2026-11-29T15:00:00-05:00", true), day)["text"]
  end

  # A chamber's "since" line: none with a roll call on the build date or none
  # on file; House items decided without one count only on the latest day
  # after its last roll call, and an item with a roll call never counts.
  def test_quiet_since
    now = Time.new(2026, 11, 30, 19, 0, 0, "-05:00")
    votes = [{ "chamber" => "senate", "vote_date" => "2026-11-30" }, { "chamber" => "house", "vote_date" => "2026-11-19" }]
    item = ->(date, vote_id = nil) { { "chamber" => "house", "decided_label" => "x", "decided_date" => date, "vote_id" => vote_id } }
    items = [item.("2026-11-18"), item.("2026-11-24"), item.("2026-11-30"), item.("2026-11-30"), item.("2026-11-30", "h1")]
    assert_equal({ "house" => "No recorded House votes since Nov. 19, 2026. On Nov. 30, 2026, the House decided 2 measures on its floor schedule without a recorded vote." },
                 Yan.quiet_since(items, votes, now))
    assert_equal({ "house" => "No recorded House votes since Nov. 19, 2026. On Nov. 24, 2026, the House decided 1 measure on its floor schedule without a recorded vote." },
                 Yan.quiet_since(items.first(2), votes, now))
    assert_equal({ "house" => "No recorded House votes since Nov. 19, 2026." }, Yan.quiet_since([], votes.last(1), now))
    assert_equal({}, Yan.quiet_since(items, [], now))
  end

  # The home page's lead vote and /votes/ say since when, when a chamber has
  # had no roll call on the build date.
  def test_quiet_lines_on_home_and_votes_pages
    pages = build
    line = pages.fetch("/index.html")[%r{<p class="small soft nums lead-quiet">(.*?)</p>}, 1]
    assert_match(/\ANo recorded House votes since [A-Z][a-z.]* \d+, \d{4}\.\z/, line)
    assert_includes pages.fetch("/votes/index.html"), %(<p class="small soft nums" data-pagefind-ignore>#{line}</p>)
  end

  def test_updated_label
    assert_equal "Updated 3:05 p.m. ET, Nov. 30, 2026", Yan.updated_label(Time.new(2026, 11, 30, 15, 5, 0, "-05:00"))
    assert_equal "Updated 9 a.m. ET, Jan. 3, 2027", Yan.updated_label(Time.new(2027, 1, 3, 9, 0, 0, "-05:00"))
  end

  # With no week to chart (Yan.home_week returns nil when there are no roll
  # calls by week), the week screen drops out and the others still build.
  def test_status_board_without_week_data
    home_week = Yan.method(:home_week)
    Yan.define_singleton_method(:home_week) { |*| nil }
    html = build.fetch("/board/index.html")
    assert_equal %w[today votes floor recent house], html.scan(/data-screen="([^"]+)"/).flatten
    refute_includes html, "board-week"
  ensure
    Yan.define_singleton_method(:home_week, home_week)
  end

  # The Keep up page: the board, a link to each of its screens, and the
  # Bluesky account; linked from the footer (What's happening) and About.
  def test_keep_up_page
    pages = build
    html = without_footer(pages.fetch("/keep-up/index.html"))
    assert_includes html, "<title>Keep up with votes · Yeas & Nays</title>"
    assert_includes html, '<h1 class="vote-h">Keep up with votes</h1>'
    assert_includes html, '<a href="/board/">status board</a>'
    # Every screen the board has, in its order: the fixture has no Senate vote,
    # so no Senate breakdown screen and no link to one.
    screens = pages.fetch("/board/index.html").scan(/data-screen="([^"]+)"/).flatten
    assert_equal %w[today votes floor week recent house], screens
    assert_equal screens, html.scan(%r{<a href="/board/\?screen=([^"]+)">}).flatten
    # /schedule/ links the board's session screen and its schedule screen.
    assert_equal %w[today floor], pages.fetch("/schedule/index.html").scan(%r{<a class="link" href="/board/\?screen=([^"]+)">}).flatten
    assert_includes html, '<a href="https://bsky.app/profile/yeasandnaysdata.com">@yeasandnaysdata.com</a>'
    assert_includes html, '<a href="/about/#bluesky">'
    # The YouTube channel: its own section here, a line on About, a footer link.
    yt = "https://www.youtube.com/@yeasandnaysdata"
    assert_includes html, %(<a href="#{yt}">Yeas &amp; Nays YouTube channel</a>)
    assert_includes pages.fetch("/about/index.html"), %(<a href="#{yt}">Yeas &amp; Nays YouTube channel</a>)
    assert_includes pages.fetch("/index.html"), %(<a class="social" href="#{yt}" aria-label="Yeas &amp; Nays on YouTube">)
    floor = pages.fetch("/index.html")[%r{<ul aria-labelledby="foot-happening">.*?</ul>}m]
    assert_includes floor, '<a href="/keep-up/">Keep up with votes</a>'
    # About's own text links Keep up, not the board (the masthead's nav does).
    about = pages.fetch("/about/index.html")[%r{<main.*</main>}m]
    assert_includes about, '<a href="/keep-up/">Keep up with votes</a>'
    refute_includes about, 'href="/board/'
  end

  def test_umami_and_its_opt_out_only_in_a_production_build
    production = with_env("production") { build }
    development = with_env(nil) { build }
    [production, development].each { |pages| assert_includes pages.keys, "/index.html" }
    # The Privacy page names Umami in its text, so look for the tags themselves.
    tag = '<script defer src="https://cloud.umami.is/script.js"'
    opt_out = 'localStorage.setItem("umami.disabled", "1")'
    production.each do |path, html|
      assert_includes html, tag, path
      assert_match(/#{Regexp.escape(tag)}[^>]* data-exclude-search="true"/, html, path)
      assert_includes html, opt_out, path
    end
    development.each do |path, html|
      refute_includes html, tag, path
      refute_includes html, opt_out, path
    end
  end

  # The sitemap lists every built HTML page but the unlisted ones by its full URL,
  # an index.html by its directory, and nothing else (no data files);
  # robots.txt points to it.
  def test_sitemap_lists_every_page_and_robots_points_to_it
    files = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "*.{html,xml,txt,json}",
                       pages: [["", "extra.html"], ["how", "notes.html"]])
    sitemap = files.fetch("/sitemap.xml")
    assert sitemap.start_with?('<?xml version="1.0" encoding="UTF-8"?>'), "XML declaration must come first"
    locs = sitemap.scan(%r{<loc>([^<]*)</loc>}).flatten
    pages = (files.keys.grep(/\.html\z/) - UNLISTED).map { |p| "https://yeasandnaysdata.com#{p.delete_suffix("index.html")}" }
    assert_includes files.keys, "/404.html"
    assert_equal locs.uniq, locs
    assert_equal pages.sort, locs.sort
    assert_includes locs, "https://yeasandnaysdata.com/votes/119/house/1/1/"
    assert_includes locs, "https://yeasandnaysdata.com/extra.html"
    assert_includes locs, "https://yeasandnaysdata.com/how/notes.html"
    assert_includes files.keys, "/activity/rollcalls.json"
    assert_equal "User-agent: *\nAllow: /\n\nSitemap: https://yeasandnaysdata.com/sitemap.xml\n", files.fetch("/robots.txt")
  end

  def with_env(value)
    saved = ENV["JEKYLL_ENV"]
    ENV["JEKYLL_ENV"] = value
    yield
  ensure
    ENV["JEKYLL_ENV"] = saved
  end
end

class AccountsTest < Minitest::Test
  def test_accounts_in_fixed_order_skipping_missing
    m = { "bluesky_url" => "https://bsky.app/profile/a.example", "mastodon_url" => "https://m.example/@a", "x_url" => "https://x.com/a", "facebook_url" => nil }
    assert_equal [{ "label" => "X", "url" => "https://x.com/a", "icon" => "x" },
                  { "label" => "Mastodon", "url" => "https://m.example/@a", "icon" => "mastodon" },
                  { "label" => "Bluesky", "url" => "https://bsky.app/profile/a.example", "icon" => "bluesky" }],
                 Yan.accounts(m)
    assert_equal [], Yan.accounts({})
  end

  def test_every_account_and_the_website_has_an_icon
    include_html = File.read(File.join(__dir__, "..", "_includes", "account_icon.html"))
    (["website"] + Yan::ACCOUNTS.map(&:last)).each { |icon| assert_includes include_html, %(when "#{icon}") }
  end

  def test_website_label_strips_only_the_leading_scheme_and_www
    assert_equal "example.house.gov", Yan.website_label("https://www.example.house.gov/")
    assert_equal "example.gov/www.page", Yan.website_label("http://example.gov/www.page")
    assert_nil Yan.website_label(nil)
  end
end
