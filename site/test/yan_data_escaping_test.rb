# Tests for _plugins/yan_data.rb: escaping. Run all with `make sitetest`.

require_relative "yan_data_helper"

# Builds the site from a one-member, one-vote export whose member name and
# measure title hold HTML's special characters (" < > & '), then checks every
# page escapes them (attributes included).
class EscapingTest < Minitest::Test
  include SiteBuild

  # Pages, plus /find/'s map file and its card facts (fetched by district-map.js).
  def build(member = MEMBER)
    build_site([member], [[VOTE, DOC]], files: "{*.html,districts.svg,districts.json}")
  end

  def test_member_name_and_measure_title_are_escaped
    built = build
    vote_page = built["/votes/119/house/1/1/index.html"]
    assert_includes vote_page, "Introduced by"
    assert_includes vote_page, "&quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co"
    assert_includes built["/members/Z000001/index.html"], "&quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe"
    pages = built.select { |_, html| html.match?(/jj|kk/i) }
    assert_includes pages.keys, "/members/Z000001/index.html"
    assert_includes pages.keys, "/members/index.html"
    assert_includes pages.keys, "/votes/119/house/1/1/index.html"
    assert_includes pages.keys, "/index.html"
    assert_includes pages["/index.html"], 'id="close-h"'
    assert_includes pages["/index.html"], 'id="against-h"'
    assert_includes pages["/votes/119/house/1/1/index.html"], '<g class="dot nay" fill="url(#hatch-R)">'
    assert_includes pages["/votes/119/house/1/1/index.html"], 'id="against-h"'
    assert_includes assert_vote_toc_resolves(pages["/votes/119/house/1/1/index.html"]), "who-voted"
    # The vote page's map keeps the default pattern ids, its zoom and its scripts.
    assert_includes pages["/votes/119/house/1/1/index.html"], '<pattern id="vmap-nay"'
    assert_includes pages["/votes/119/house/1/1/index.html"], 'data-zoom="in"'
    assert_includes pages["/votes/119/house/1/1/index.html"], '<script src="/assets/js/vote-map.js" defer></script>'

    # The district map's card facts are a JSON file, where quotes are
    # JSON-escaped rather than HTML-escaped (and "<" is \u003c). Its shapes
    # (districts.svg, with each district's member in a <title>) are scanned below.
    people = pages.delete("/find/districts.json")
    refute_includes people, "<"
    assert_equal %q(Jane "JJ" <jj> O'Jay & Doe), JSON.parse(people)["AL-4"]["rep"]["name"]
    assert_includes pages.keys, "/find/districts.svg"
    # Likewise the vote page's state map seats.
    seats = %r{<script type="application/json" data-seats>(.*?)</script>}m
    vote = pages.fetch("/votes/119/house/1/1/index.html")
    assert_includes JSON.parse(vote[seats, 1])["AL-4"]["title"], %q(Jane "JJ" <jj> O'Jay & Doe (R))
    # And its letter facts for "Write to your members", where "<" is \u003c.
    letter = %r{<script type="application/json" data-letter>(.*?)</script>}m
    refute_includes vote[letter, 1], "<"
    assert_includes JSON.parse(vote[letter, 1])["about"], %q(A bill to name the "KK" <kk> O'Kay & Co Post Office)
    pages["/votes/119/house/1/1/index.html"] = vote.sub(seats, "").sub(letter, "")
    # And the status board's breakdown screen, which draws the same map.
    board = pages.fetch("/board/index.html")
    assert_includes JSON.parse(board[seats, 1])["AL-4"]["title"], %q(Jane "JJ" <jj> O'Jay & Doe (R))
    pages["/board/index.html"] = board.sub(seats, "")
    # About's channel trailer has a YouTube id that may happen to contain jj
    # or kk; it isn't member data, so it's left out of the scan.
    trailer = YAML.load_file(File.expand_path("../_config.yml", __dir__))["youtube_trailer"]
    pages.transform_values! { |html| html.gsub(trailer, "") } if trailer

    pages.each do |path, html|
      # Escaped, "JJ" and <jj> both read ;jj& (from &quot;JJ&quot; and &lt;jj&gt;).
      html.scan(/.?(?:jj|kk).?/i).each do |hit|
        assert_match(/\A;(jj|kk)&\z/i, hit, "#{path}: quote or angle bracket not escaped")
      end
      ["O'Jay", "O'Kay", "& Doe", "& Co"].each do |raw|
        refute_includes html, raw, "#{path}: apostrophe or ampersand not escaped"
      end
    end
  end

  # The sponsor's portrait (bioguide ID, initials underneath) sits beside the line.
  def test_sponsor_portrait_beside_introduced_by
    page = build["/votes/119/house/1/1/index.html"]
    line = page[%r{<div class="sponsor-line">.*?</div>}m]
    assert_includes line, '<span class="portrait sm">'
    assert_includes line, "congress/225x275/Z000001.jpg"
    assert_includes line, '<span class="initials" aria-hidden="true" data-pagefind-ignore>JD</span>'
    assert_includes line, "Introduced by"
  end

  # A vote with no sponsor (a Speaker election) has no sponsor line.
  def test_no_sponsor_line_without_a_sponsor
    vote = VOTE.merge("sponsor_bioguide_id" => nil)
    page = build_site([MEMBER], [[vote, DOC]])["/votes/119/house/1/1/index.html"]
    refute_includes page, "sponsor-line"
    refute_includes page, "Introduced by"
  end

  # The sponsor's party and seat are as of introduction, not the member's latest.
  def test_sponsor_code_is_as_of_introduction
    senator = MEMBER.merge("party" => "I", "chamber" => "senate", "district" => nil)
    code = lambda do |vote|
      build_site([senator], [[VOTE.merge(vote), DOC]])["/votes/119/house/1/1/index.html"][/Introduced by.*?<\/a> \(([^)]*)\)/, 1]
    end
    assert_equal "R-AL-4", code.call("sponsor_party" => "R", "sponsor_chamber" => "house",
                                     "sponsor_state" => "AL", "sponsor_district" => 4)
    # Data exported before those columns: the member's latest.
    assert_equal "I-AL", code.call({})
  end

  # The rest of the feed's text: a candidate's name as a position (tallies,
  # filters, rows), amendment, tie-breaker and source fields, and a second
  # member whose state, party and initials hold the special characters.
  def test_positions_vote_fields_and_member_codes_are_escaped
    other = MEMBER.merge("bioguide_id" => "Z000002", "official_full_name" => %q(Will "WQ" <wq> O'Wee & Two),
                         "first_name" => "&", "last_name" => "<Two", "state" => %q("WQ" <wq>),
                         "party" => %q("WQ" <wq>), "website_url" => nil, "x_url" => nil)
    candidate = %q("VQ" <vq> O'Vee & Co)
    speaker = VOTE.merge("vote_id" => "h119-1-0002", "roll_number" => 2, "question" => "Election of the Speaker",
                         "result" => "Doe (AL)", "measure_title" => nil, "bill_type" => nil, "congress_gov_url" => nil,
                         "sponsor_bioguide_id" => nil, "yeas_needed" => nil, "bot_posts" => true)
    speaker_doc = DOC.merge("positions" => { "Z000001" => candidate, "Z000002" => candidate },
                            "party_totals" => { "R" => { "other" => 1 } }, "against_party_majority" => [])
    amendment = VOTE.merge("vote_id" => "h119-1-0003", "roll_number" => 3, "question" => "On Agreeing to the Amendment",
                           "amendment_number" => %q("VQ" <vq> 1), "amendment_purpose" => "To add a section.",
                           "tie_breaker_by" => %q("VQ" <vq> O'Vee & VP), "tie_breaker_vote" => %q("VQ" <vq> Yea),
                           "source_url" => %q(https://clerk.house.gov/?q="vq"<vq>&x='vq'),
                           "congress_gov_url" => %q(https://www.congress.gov/?q="vq"<vq>&x='vq'))
    amendment_doc = DOC.merge("positions" => { "Z000001" => "Nay", "Z000002" => "Yea" })
    built = build_site([MEMBER, other], [[VOTE, DOC], [speaker, speaker_doc], [amendment, amendment_doc]])

    speaker_page = built.fetch("/votes/119/house/1/2/index.html")
    escaped = "&quot;VQ&quot; &lt;vq&gt; O&#39;Vee &amp; Co"
    assert_includes speaker_page, %(<option>#{escaped}</option>)
    assert_includes speaker_page, %(data-position="#{escaped}")
    amendment_page = built.fetch("/votes/119/house/1/3/index.html")
    assert_includes amendment_page, "Amendment &quot;VQ&quot; &lt;vq&gt; 1:"
    assert_includes amendment_page, %(href="https://clerk.house.gov/?q=&quot;vq&quot;&lt;vq&gt;&amp;x=&#39;vq&#39;")
    assert_includes amendment_page, %(href="https://www.congress.gov/text?q=&quot;vq&quot;&lt;vq&gt;&amp;x=&#39;vq&#39;")
    assert_includes amendment_page, %(data-party="&quot;WQ&quot; &lt;wq&gt;" data-state="&quot;WQ&quot; &lt;wq&gt;")
    assert_includes built.fetch("/members/Z000002/index.html"), %(<span class="initials" aria-hidden="true" data-pagefind-ignore>&amp;&lt;</span>)
    assert_includes built.fetch("/members/index.html"), %(<option value="&quot;WQ&quot; &lt;wq&gt;">)

    # Map and card data are JSON in script tags (checked above); drop them.
    scripts = %r{<script type="application/json" data-(?:people|seats|letter)>.*?</script>}m
    assert_includes JSON.parse(amendment_page[%r{data-letter>(.*?)</script>}m, 1])["source"], %q(?q="vq"<vq>&x='vq')
    pages = built.transform_values { |html| html.gsub(scripts, "") }.select { |_, html| html.match?(/vq|wq/i) }
    assert_includes pages.keys, "/votes/119/house/1/2/index.html"
    assert_includes pages.keys, "/members/Z000002/index.html"
    pages.each do |path, html|
      html.scan(/.?(?:vq|wq).?/i).each do |hit|
        assert_match(/\A;(vq|wq)&\z/i, hit, "#{path}: quote or angle bracket not escaped")
      end
      ["O'Vee", "O'Wee", "& Co", "& VP", "& Two", "='vq'"].each do |raw|
        refute_includes html, raw, "#{path}: apostrophe or ampersand not escaped"
      end
    end
  end

  # The pipeline sanitizes CRS summaries, but in a job that runs third-party
  # code; the site build re-checks them and escapes the version label.
  def test_summary_keeps_only_bare_allowed_tags_and_escapes_the_version
    hostile = { "version" => %q(Introduced "<vv>"), "version_date" => "2025-01-03",
                "html" => %q(<p>Keeps <strong>bold</strong> &amp; lists</p><ul><li>one</li></ul>) +
                          %q(<script>alert(1)</script><p onclick="x">a</p><img src=x onerror=y><a href="/">b</a>) }
    built = build_site([MEMBER], [[VOTE, DOC.merge("summary" => hostile)]])
    page = built["/votes/119/house/1/1/index.html"]
    assert_equal "<p>Keeps <strong>bold</strong> &amp; lists</p><ul><li>one</li></ul>" \
                 "&lt;script&gt;alert(1)&lt;/script&gt;&lt;p onclick=\"x\"&gt;a&lt;/p&gt;" \
                 "&lt;img src=x onerror=y&gt;&lt;a href=\"/\"&gt;b&lt;/a&gt;",
                 page[%r{<div class="crs-text">(.*?)</div>}m, 1]
    assert_includes page, "Version: Introduced &quot;&lt;vv&gt;&quot;,"
  end

  # A summary with no usable text reads as none, without the CRS credit line.
  # Each entity and character gets its own summary, so one the check misses
  # fails here instead of hiding behind another that it matches.
  def test_a_summary_without_text_reads_as_no_summary
    base = { "version" => "Introduced", "version_date" => "2025-01-03" }
    entities = %w[&nbsp; &NBSP; &ensp; &EMSP; &thinsp; &zwnj; &ZWJ; &shy; &lrm; &RLM;
                  &#9; &#10; &#13; &#32; &#160; &#173; &#8194; &#08195; &#8201; &#8203; &#8204; &#08205;
                  &#8206; &#08207; &#8232; &#8233; &#8288; &#65279;
                  &#x9; &#x0a; &#xD; &#x20; &#xA0; &#xAD; &#x2002; &#X2003; &#x2009; &#x200B; &#x0200b; &#x200c;
                  &#X200D; &#x200E; &#x200f; &#x2028; &#X02029; &#x2060; &#xFEFF; &#x0feff;
                  &#847; &#x34F; &#8289; &#8290; &#8291; &#8292; &#x2061; &#6158; &#x180E; &#65024; &#xFE0F;]
    characters = [0xAD, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x2028, 0x2029, 0x2060, 0xFEFF,
                  0x34F, 0x2061, 0x2062, 0x2063, 0x2064, 0x180E, 0xFE00, 0xFE0F]
                 .map { |c| c.chr(Encoding::UTF_8) }
    blanks = ["", " <p> </p><br>\n", "<p>\0</p>"] + (entities + characters).map { |e| "<p>#{e}</p>" }
    summaries = [base.merge("html" => 1), "<p>a</p>"] + blanks.map { |html| base.merge("html" => html) }
    votes = summaries.each_with_index.map do |summary, i|
      [VOTE.merge("vote_id" => format("h119-1-%04d", i + 1), "roll_number" => i + 1), DOC.merge("summary" => summary)]
    end
    built = build_site([MEMBER], votes)
    (1..summaries.size).each do |roll|
      page = built.fetch("/votes/119/house/1/#{roll}/index.html")
      assert_includes page, "No Congressional Research Service summary of", roll
      refute_includes page, "By the Congressional Research Service", roll
    end
  end

  # A numeric entity is blank only when the character it names is; a letter,
  # an angle bracket or a number no character has is text, and stops nothing.
  def test_numeric_entities_that_are_not_blank_are_text
    ["&#65;", "&#x41;", "&#60;", "&#xD800;", "&#99999999999;", "&#x110000;"].each do |text|
      refute Yan.blank_html?("<p>#{text}</p>"), text
    end
  end

  # A missing or unreadable version date is left out of the credit line.
  def test_a_summary_without_a_valid_version_date_still_builds
    votes = [nil, "Jan. 3", 20_250_103].each_with_index.map do |date, i|
      summary = { "version" => "Introduced", "version_date" => date, "html" => "<p>a</p>" }
      [VOTE.merge("vote_id" => "h119-1-000#{i + 1}", "roll_number" => i + 1), DOC.merge("summary" => summary)]
    end
    built = build_site([MEMBER], votes)
    (1..3).each do |roll|
      assert_includes built.fetch("/votes/119/house/1/#{roll}/index.html"), "Version: Introduced.", roll
    end
  end

  # Other text, even an entity, is a summary; a missing or blank version label
  # is left out of the credit line, keeping the date when there is one.
  def test_a_summary_without_a_version_label
    summaries = [{ "html" => "<p>&nbsp;&#8203;&shy;a&ensp;&#xFEFF;&lrm;\u200B</p>" }, { "html" => "<p>&amp;</p>", "version" => " ", "version_date" => "2025-01-03" },
                 { "html" => "<p>a</p>", "version" => 1, "version_date" => "Jan. 3" },
                 { "html" => "<p>a</p>", "version" => " \t" }]
    votes = summaries.each_with_index.map do |summary, i|
      [VOTE.merge("vote_id" => "h119-1-000#{i + 1}", "roll_number" => i + 1), DOC.merge("summary" => summary)]
    end
    built = build_site([MEMBER], votes)
    pages = (1..4).map { |roll| built.fetch("/votes/119/house/1/#{roll}/index.html") }
    pages.each { |page| refute_includes page, "Version:" }
    assert_includes pages[0], "Library of Congress, as published.<"
    assert_includes pages[1], "as published. Version dated Jan. 3, 2025."
    assert_includes pages[2], "Library of Congress, as published.<"
    assert_includes pages[3], "Library of Congress, as published.<"
  end

  def test_summary_tags_match_the_pipeline_allowlist
    py = File.read(File.expand_path("../../src/yan/export/summary_html.py", __dir__))
    assert_equal py[/^ALLOWED = \{(.*)\}$/, 1].scan(/"(\w+)"/).flatten.sort, Yan::SUMMARY_TAGS.sort
  end

  # The map's size, party codes and city label positions come from our own
  # build, but are escaped anyway; this feeds them HTML's special characters.
  def test_find_page_escapes_map_size_party_and_city_fields
    hostile = %q(1 "ZQ" <zq> O'Qx & Q)
    real = Yan.method(:district_map)
    Yan.define_singleton_method(:district_map) do |map, members|
      real.call(map, members).merge("width" => hostile, "height" => hostile).tap do |m|
        m["districts"].each { |d| d["rep_party"] = hostile }
        m["cities"].each { |c| c.merge!("tier" => hostile, "x" => hostile, "y" => hostile) }
      end
    end
    built = begin
      build
    ensure
      Yan.define_singleton_method(:district_map, real)
    end
    page, svg = built.fetch("/find/index.html"), built.fetch("/find/districts.svg")

    escaped = "1 &quot;ZQ&quot; &lt;zq&gt; O&#39;Qx &amp; Q"
    assert_includes page, %(style="aspect-ratio: #{escaped} / #{escaped}")
    assert_includes svg, %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{escaped} #{escaped}")
    assert_includes svg, "Jane &quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe (#{escaped})</title>"
    assert_includes svg, %(<g class="city t#{escaped}" transform="translate(#{escaped} #{escaped})">)
    [page, svg].each do |html|
      html.scan(/.?zq.?/i).each { |hit| assert_match(/\A;zq&\z/i, hit, "quote or angle bracket not escaped") }
      ["O'Qx", "& Q"].each { |raw| refute_includes html, raw, "apostrophe or ampersand not escaped" }
    end
  end

  # The fixture's Congress (119) uses the real site/_maps/119.json.
  def test_find_page_draws_every_district_linked_to_its_member
    pages = build
    page = pages.fetch("/find/index.html")
    # district-map.js calls the zoom map-zoom.js defines, so it has to load second.
    assert_operator page.index("/assets/js/map-zoom.js"), :<, page.index("/assets/js/district-map.js")
    # The page holds only a frame for the map, which district-map.js fills from
    # the map file and card facts (none of the map's 1 MB is in the page itself);
    # without JS, the map file shows in an <object>.
    assert_includes page, '<div class="dmap-frame" data-map="/find/districts.svg" data-people="/find/districts.json"'
    assert_includes page, '<noscript><object type="image/svg+xml" data="/find/districts.svg" aria-hidden="true"></object></noscript>'
    refute_includes page, " data-seat="
    assert_operator page.bytesize, :<, 30_000
    assert_equal 435, JSON.parse(pages.fetch("/find/districts.json")).size

    html = pages.fetch("/find/districts.svg")
    assert html.start_with?('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ')
    assert_equal 435, html.scan(" data-seat=").size
    # Links leave the <object> for the member's page (without JS).
    assert_equal 435, html.scan(' target="_top"').size
    assert_match(%r{<a href="/members/Z000001/" target="_top" tabindex="-1" data-seat="AL-4"><path d="M[^"]+"/><title>Alabama, 4th District: Jane &quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe \(R\)</title></a>}, html)
    assert_includes html, '<a href="/members/?state=AL" target="_top" tabindex="-1" data-seat="AL-1">'
    assert_includes html, "<title>Alabama, 1st District: vacant</title>"
    assert_match(%r{<g class="city t2 left" transform="translate\([\d.]+ [\d.]+\)"><circle/><text>Long Beach</text></g>}, html)
    # A label beside a larger city's dot is drawn to its left; the larger one is not.
    assert_match(%r{<g class="city t1 left" [^>]+><circle/><text>Fort Worth</text></g>}, html)
    assert_match(%r{<g class="city t1" [^>]+><circle/><text>Dallas</text></g>}, html)
    assert_match(%r{<text>Nashville</text>}, html)
    # The members page reads ?state= into its State filter by the select's name.
    assert_includes pages.fetch("/members/index.html"), '<select id="m-state" class="field" name="state" data-filter="state">'
    home = pages.fetch("/index.html")
    assert_includes home, '<a class="button" href="/find/">Find by ZIP code or map</a>'
    assert_includes home, '<a class="button" href="/members/">Browse all members</a>'
    # The masthead box is the homepage's only search box.
    assert_equal 1, home.scan('type="search"').size
  end

  def test_member_page_lists_official_links
    html = build.fetch("/members/Z000001/index.html")
    assert_includes html, "Official links"
    assert_includes html, '<a class="link" href="tel:+12022250000">202-225-0000</a>'
    assert_includes html, "1 Example House Office Building"
    assert_includes html, '<a class="link" href="https://bioguide.congress.gov/search/bio/Z000001">Bioguide entry</a>'
    icons = html[%r{<ul class="account-icons">.*?</ul>}m]
    assert_equal 3, icons.scan(%r{<li><a href="[^"]*" title="[^"]*"><svg viewBox="0 0 24 24"[^>]*><(path|g) }).size
    assert_equal ['https://example.house.gov/?n=&quot;jj&quot;', "https://x.com/&quot;jj&quot;", "https://example.social/@ex"],
                 icons.scan(/<a href="([^"]*)"/).flatten
    assert_equal ["Website (example.house.gov/?n=&quot;jj&quot;)", "X", "Mastodon"],
                 icons.scan(%r{<span class="visually-hidden">([^<]*)</span>}).flatten
    refute_includes html, "Official accounts"
    refute_includes html, "Contact form"
  end

  def test_member_page_links_to_the_fec_candidate_page_only_when_an_id_is_listed
    html = build(MEMBER.merge("fec_candidate_id" => "H2CA00002")).fetch("/members/Z000001/index.html")
    assert_includes html, '<dt>Campaign finance</dt><dd><a class="link" href="https://www.fec.gov/data/candidate/H2CA00002/">FEC candidate page</a></dd>'
    refute_includes build.fetch("/members/Z000001/index.html"), "Campaign finance"
  end

  def test_member_with_only_a_phone_has_no_icon_row
    links = %w[website_url office x_url mastodon_url]
    html = build(MEMBER.reject { |k, _| links.include?(k) }).fetch("/members/Z000001/index.html")
    assert_includes html, "Official links"
    refute_includes html, "account-icons"
  end

  def test_member_without_other_links_shows_only_bioguide_and_phone_without_tel_is_text
    links = %w[website_url phone phone_tel office x_url mastodon_url]
    html = build(MEMBER.reject { |k, _| links.include?(k) }).fetch("/members/Z000001/index.html")
    assert_includes html, "Bioguide entry"
    refute_includes html, "account-icons"
    refute_includes html, "Washington office"

    html = build(MEMBER.merge("phone" => "202-225-0000 ext. 5", "phone_tel" => nil)).fetch("/members/Z000001/index.html")
    assert_includes html, '<dd class="nums">202-225-0000 ext. 5</dd>'
    refute_includes html, "tel:"
  end
end
