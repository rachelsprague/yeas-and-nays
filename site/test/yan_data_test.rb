# Tests for _plugins/yan_data.rb. Run with `make sitetest`.

require "minitest/autorun"
require "jekyll"
require "yaml"
require "json"
require "tmpdir"
require "fileutils"
require_relative "../_plugins/yan_data"

class ProcedureTest < Minitest::Test
  PROCEDURES = YAML.load_file(File.expand_path("../_data/procedures.yml", __dir__))

  def key(question, measure_title: nil, bill_type: nil)
    Yan.procedure({ "question" => question, "measure_title" => measure_title, "bill_type" => bill_type },
                  PROCEDURES)&.fetch("key")
  end

  def test_rule_needs_a_consideration_title
    assert_equal "rule", key("On Agreeing to the Resolution",
                             measure_title: "Providing for consideration of the bill (H.R. 1)")
    assert_equal "passage", key("On Agreeing to the Resolution", measure_title: "Expressing support for X")
  end

  # The question reads only "On Agreeing to the Resolution", so the title tells
  # an expulsion apart; a motion to table one is still a motion to table.
  def test_expulsion_needs_an_expulsion_title
    assert_equal "expel", key("On Agreeing to the Resolution",
                              measure_title: "Providing for the expulsion of Representative X from the House")
    assert_equal "expel", key("On the Resolution", measure_title: "Expelling Senator X")
    assert_equal "table", key("On Motion to Table", measure_title: "Expelling Representative X")
    more = Yan.procedure({ "question" => "On Agreeing to the Resolution", "measure_title" => "Expelling X" },
                         PROCEDURES)["more"]
    assert_equal({ "url" => "/how/expulsion/", "label" => "How expulsion works" }, more)
    assert_nil Yan.procedure({ "question" => "On Passage" }, PROCEDURES)["more"]
  end

  # Likewise a censure: only the vote on the resolution itself is a censure
  # vote; a motion to table or refer one keeps its own definition.
  def test_censure_needs_a_censure_title
    assert_equal "censure", key("On Agreeing to the Resolution",
                                measure_title: "Censuring Representative X of Y")
    assert_equal "censure", key("On the Resolution", measure_title: "Censuring and condemning Senator X")
    assert_equal "table", key("On Motion to Table", measure_title: "Censuring Representative X")
    assert_equal "refer", key("On Motion to Refer", measure_title: "Censuring Representative X")
    assert_equal "passage", key("On Agreeing to the Resolution", measure_title: "Expressing support for censure reform")
    more = Yan.procedure({ "question" => "On Agreeing to the Resolution", "measure_title" => "Censuring X" },
                         PROCEDURES)["more"]
    assert_equal({ "url" => "/how/censure/", "label" => "How censure works" }, more)
  end

  # A Speaker election, on any ballot, links the leadership explainer.
  def test_a_speaker_election_links_the_leaders_explainer
    more = Yan.procedure({ "question" => "Election of the Speaker" }, PROCEDURES)["more"]
    assert_equal({ "url" => "/how/leaders/", "label" => "How congressional leaders are chosen" }, more)
  end

  # Concur votes, in either chamber's wording, link the amendments explainer.
  def test_concur_votes_link_the_amendments_explainer
    link = { "url" => "/how/amendments-between-chambers/", "label" => "Amendments between the House and Senate" }
    ["On Motion to Concur in the Senate Amendment",
     "On the Motion (Motion to Concur in the House Amendment to S. 1)",
     "On Motion to Concur in the Senate Amendment with an Amendment"].each do |q|
      assert_equal link, Yan.procedure({ "question" => q }, PROCEDURES)["more"], q
    end
  end

  # Override votes, in either chamber's wording, link the veto explainer.
  def test_veto_override_votes_link_the_vetoes_explainer
    link = { "url" => "/how/vetoes/", "label" => "How vetoes work" }
    ["Passage, Objections of the President To The Contrary Notwithstanding",
     "On Overriding the Veto H.R. 185"].each do |q|
      assert_equal link, Yan.procedure({ "question" => q }, PROCEDURES)["more"], q
    end
  end

  def test_specific_patterns_win_over_general_ones
    assert_equal "concur_amendment", key("On Motion to Concur in the Senate Amendment with an Amendment")
    assert_equal "concur", key("On Motion to Concur in the Senate Amendment")
    assert_equal "suspend", key("On Motion to Suspend the Rules and Pass, as Amended")
    assert_equal "table", key("On Motion to Table the Motion to Reconsider")
    assert_equal "cloture", key("On the Cloture Motion")
  end

  def test_matching_ignores_case
    assert_equal "previous_question", key("ON ORDERING THE PREVIOUS QUESTION")
  end

  def test_veto_override_questions_in_both_chambers
    assert_equal "veto_override", key("Passage, Objections of the President To The Contrary Notwithstanding")
    assert_equal "veto_override", key("On Overriding the Veto")
    assert_equal "veto_override", key("On the Veto Message")
  end

  def test_quorum_calls
    assert_equal "quorum", key("Call of the House")
    assert_equal "quorum_states", key("Call by States")
  end

  def test_retaining_divisions
    assert_equal "retain_division", key("On Retaining Division A")
    assert_equal "retain_division", key("On Retaining Divisions B and C")
  end

  def test_unknown_question_has_no_definition
    assert_nil key("On Something New")
    assert_nil key(nil)
  end

  def test_measure_note_only_on_passage_votes
    passage = Yan.procedure({ "question" => "On Passage", "bill_type" => "hr" }, PROCEDURES)
    assert_match(/\ABills become law/, passage["measure_note"])

    suspend = Yan.procedure({ "question" => "On Motion to Suspend the Rules and Pass", "bill_type" => "hres" },
                            PROCEDURES)
    assert_match(/\ASimple resolutions/, suspend["measure_note"])

    assert_nil Yan.procedure({ "question" => "On Motion to Recommit", "bill_type" => "hr" },
                             PROCEDURES)["measure_note"]
    assert_nil Yan.procedure({ "question" => "On the Nomination", "bill_type" => nil }, PROCEDURES)["measure_note"]
  end

  def test_empty_procedures
    assert_nil Yan.procedure({ "question" => "On Passage" }, {})
  end

  # Keys are the dictionary page's anchors and its term pages' paths
  # (/how/dictionary/{key}/), so each is unique across all
  # three lists, and none is an id the page already uses; each has a term and
  # a definition, so no entry renders empty.
  def test_every_entry_has_a_unique_key
    entries = %w[questions measures terms].flat_map { |list| PROCEDURES[list] }
    assert_empty entries.reject { |e| e["term"].to_s.strip != "" && e["definition"].to_s.strip != "" }
    keys = entries.map { |e| e["key"] }
    assert_empty keys.select { |k| k.nil? || k !~ /\A[a-z][a-z_]*\z/ }
    assert_equal keys.uniq, keys
    refute_includes keys, "main"
    refute_includes keys, "terms"
  end

  def test_dictionary_sorts_every_entry_and_resolves_see_also
    entries = Yan.dictionary(PROCEDURES)
    assert_equal %w[questions measures terms].sum { |list| PROCEDURES[list].size }, entries.size
    terms = entries.map { |e| e["term"] }
    assert_equal terms.sort_by(&:downcase), terms
    filibuster = entries.find { |e| e["key"] == "filibuster" }
    assert_equal "/how/dictionary/filibuster/", filibuster["url"]
    assert_equal [{ "key" => "cloture", "term" => "Cloture (Senate)", "url" => "/how/dictionary/cloture/" }],
                 filibuster["see"]
    assert_equal({ "url" => "/how/expulsion/", "label" => "How expulsion works" },
                 entries.find { |e| e["key"] == "expel" }["more"])
    assert_equal [], entries.find { |e| e["key"] == "bill" }["see"]
  end

  def test_dictionary_stops_on_an_unknown_see_also_key
    procedures = { "terms" => [{ "key" => "a", "term" => "A", "definition" => "x", "see" => ["nope"] }] }
    assert_raises(KeyError) { Yan.dictionary(procedures) }
  end
end

# build_site's extra pages, added once the source is read.
Jekyll::Hooks.register :site, :post_read do |site|
  site.config.fetch("test_pages", []).each do |dir, name, data|
    site.pages << Jekyll::PageWithoutAFile.new(site, site.source, dir, name).tap do |p|
      p.content = "<p>Test page</p>"
      p.data.merge!(data) if data
    end
  end
end

# Builds the site from a small export written to a temp dir.
module SiteBuild
  SOURCE = File.expand_path("..", __dir__)

  # Every link in a vote page's "On this page" goes to an id on that page; returns
  # the linked ids, so a test can check which sections are listed.
  def assert_vote_toc_resolves(html)
    toc = html[%r{<nav class="toc small vote-toc" aria-label="On this page"[^>]*>(.*?)</nav>}m, 1]
    refute_nil toc
    links = toc.scan(/href="#([^"]+)"/).flatten
    links.each { |id| assert_includes html, %(id="#{id}"), "On this page links ##{id}, not on the page" }
    links
  end

  # A page without its footer, which links every "How it works" page.
  def without_footer(html)
    html.sub(%r{<footer.*</footer>}m, "")
  end

  # Returns { "/path/index.html" => html } for every page built from these
  # members and [vote, vote file] pairs, plus a floor schedule export, a build
  # time (Eastern) and members' bill files ({ bioguide_id => file }) when given.
  # `pages` adds pages the source doesn't have, as [[dir, name]] pairs; `cards`
  # is the link card folder, relative to the source (none by default);
  # `corrections` is corrections.json's list, `committees` committees.json's and
  # `closed_meetings` closed_meetings.json's, `hearings` hearings.json's,
  # `open_meetings` open_meetings.json's and `court`
  # supreme_court_arguments.json's (no file by default).
  def build_site(members, votes, files: "*.html", schedule: nil, time: nil, member_files: {}, pages: [], cards: nil,
                 congress: 119, corrections: nil, committees: nil, closed_meetings: nil, hearings: nil,
                 open_meetings: nil,
                 senate_actions: nil, laws: nil, awaiting: nil, court: nil, funnel: nil, session_days: nil,
                 voice_confirmations: nil)
    Dir.mktmpdir do |tmp|
      data = File.join(tmp, "data")
      FileUtils.mkdir_p([File.join(data, "votes"), File.join(data, "members")])
      write = ->(path, obj) { File.write(File.join(data, path), JSON.generate(obj)) }
      write.call("meta.json", { "congress" => congress, "has_sponsored_bills" => true })
      members = members.map { |m| { "last_congress" => congress }.merge(m) }
      write.call("members.json", { "members" => members })
      write.call("votes.json", { "votes" => votes.map(&:first) })
      votes.each { |v, doc| write.call("votes/#{v["vote_id"]}.json", doc) }
      members.each do |m|
        file = member_files.fetch(m["bioguide_id"], { "sponsored" => [], "cosponsored" => [] })
        # Bills given as a plain list are the 119th's; the export groups them by Congress.
        file = file.to_h do |k, v|
          grouped = %w[sponsored cosponsored].include?(k) && v.is_a?(Array) && !v.first&.key?("bills")
          [k, grouped ? [{ "congress" => 119, "bills" => v }] : v]
        end
        write.call("members/#{m["bioguide_id"]}.json", file)
      end
      write.call("floor_schedule.json", schedule) if schedule
      write.call("corrections.json", { "corrections" => corrections }) if corrections
      write.call("committees.json", { "committees" => committees }) if committees
      write.call("closed_meetings.json", { "meetings" => closed_meetings }) if closed_meetings
      write.call("hearings.json", { "hearings" => hearings }) if hearings
      write.call("open_meetings.json", { "meetings" => open_meetings }) if open_meetings
      write.call("senate_floor_actions.json", { "actions" => senate_actions }) if senate_actions
      write.call("senate_voice_confirmations.json", { "days" => voice_confirmations }) if voice_confirmations
      if laws || awaiting
        write.call("laws_and_vetoes.json", { "outcomes" => laws || [], "awaiting" => awaiting || [] })
      end
      write.call("supreme_court_arguments.json", { "arguments" => court }) if court
      write.call("bill_funnel.json", funnel) if funnel
      write.call("session_days.json", session_days) if session_days

      config = {
        "source" => SOURCE, "destination" => File.join(tmp, "_site"), "yan_data" => data,
        "plugins_dir" => File.join(tmp, "none"), # yan_data.rb is already loaded above
        "quiet" => true
      }
      config["time"] = time if time
      # Never the real assets/cards/, which `yan cards` fills with cards for real vote IDs.
      config["yan_cards"] = cards || "assets/no-cards"
      config["test_pages"] = pages
      site = Jekyll::Site.new(Jekyll.configuration(config))
      site.process
      Dir[File.join(tmp, "_site", "**", files)].to_h { |f| [f.delete_prefix("#{tmp}/_site"), File.read(f)] }
    end
  end
end

# Builds the site from a one-member, one-vote export whose member name and
# measure title hold HTML's special characters (" < > & '), then checks every
# page escapes them (attributes included).
class EscapingTest < Minitest::Test
  include SiteBuild

  MEMBER = {
    "bioguide_id" => "Z000001", "official_full_name" => %q(Jane "JJ" <jj> O'Jay & Doe), "first_name" => "Jane",
    "last_name" => "Doe", "party" => "R", "caucus_party" => "R", "chamber" => "house", "state" => "AL",
    "district" => 4, "is_current" => true, "is_voting_member" => true,
    # Links holding the quoted name too, so the escaping check covers their attributes.
    "website_url" => 'https://example.house.gov/?n="jj"', "phone" => "202-225-0000", "phone_tel" => "+12022250000",
    "office" => "1 Example House Office Building", "x_url" => 'https://x.com/"jj"', "mastodon_url" => "https://example.social/@ex"
  }.freeze

  VOTE = {
    "vote_id" => "h119-1-0001", "congress" => 119, "chamber" => "house", "session" => 1, "roll_number" => 1,
    "vote_date" => "2025-01-03", "question" => "On Passage", "result" => "Passed", "bill_type" => "hr",
    "measure_title" => %q(A bill to name the "KK" <kk> O'Kay & Co Post Office), "sponsor_bioguide_id" => "Z000001",
    # Shows the summary section and its "Introduced by" sponsor line.
    "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/house-bill/1",
    # Puts the title and the member's name in the home page's closest and
    # against-majority modules too.
    "yea_count" => 0, "nay_count" => 1, "yeas_needed" => 1, "required_share" => "1/2",
    "bot_posts" => true, "against_party_majority_count" => 1
  }.freeze

  DOC = {
    "positions" => { "Z000001" => "Nay" }, "party_totals" => { "R" => { "no" => 1 } },
    # A caucus majority the member voted against, so the against-majority lists name them.
    "caucus_majority_position" => { "R" => "yes" },
    "against_party_majority" => [{ "bioguide_id" => "Z000001", "position" => "Nay" }], "summary" => nil
  }.freeze

  def build(member = MEMBER)
    build_site([member], [[VOTE, DOC]])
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
    assert_includes assert_vote_toc_resolves(pages["/votes/119/house/1/1/index.html"]), "against-h"
    # The vote page's map keeps the default pattern ids, its zoom and its scripts.
    assert_includes pages["/votes/119/house/1/1/index.html"], '<pattern id="vmap-nay"'
    assert_includes pages["/votes/119/house/1/1/index.html"], 'data-zoom="in"'
    assert_includes pages["/votes/119/house/1/1/index.html"], '<script src="/assets/js/vote-map.js" defer></script>'

    # The district map's card data is JSON in a script tag, where quotes are
    # JSON-escaped rather than HTML-escaped (and "</" can't appear).
    people = %r{<script type="application/json" data-people>(.*?)</script>}m
    find = pages.fetch("/find/index.html")
    assert_equal %q(Jane "JJ" <jj> O'Jay & Doe), JSON.parse(find[people, 1])["AL-4"]["rep"]["name"]
    pages["/find/index.html"] = find.sub(people, "")
    # Likewise the vote page's state map seats.
    seats = %r{<script type="application/json" data-seats>(.*?)</script>}m
    vote = pages.fetch("/votes/119/house/1/1/index.html")
    assert_includes JSON.parse(vote[seats, 1])["AL-4"]["title"], %q(Jane "JJ" <jj> O'Jay & Doe (R))
    pages["/votes/119/house/1/1/index.html"] = vote.sub(seats, "")
    # And the status board's breakdown screen, which draws the same map.
    board = pages.fetch("/board/index.html")
    assert_includes JSON.parse(board[seats, 1])["AL-4"]["title"], %q(Jane "JJ" <jj> O'Jay & Doe (R))
    pages["/board/index.html"] = board.sub(seats, "")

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
    scripts = %r{<script type="application/json" data-(?:people|seats)>.*?</script>}m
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
    html = begin
      build.fetch("/find/index.html")
    ensure
      Yan.define_singleton_method(:district_map, real)
    end

    escaped = "1 &quot;ZQ&quot; &lt;zq&gt; O&#39;Qx &amp; Q"
    assert_includes html, %(<svg viewBox="0 0 #{escaped} #{escaped}")
    assert_includes html, "Jane &quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe (#{escaped})</title>"
    assert_includes html, %(<g class="city t#{escaped}" transform="translate(#{escaped} #{escaped})">)
    html.scan(/.?zq.?/i).each { |hit| assert_match(/\A;zq&\z/i, hit, "quote or angle bracket not escaped") }
    ["O'Qx", "& Q"].each { |raw| refute_includes html, raw, "apostrophe or ampersand not escaped" }
  end

  # The fixture's Congress (119) uses the real site/_maps/119.json.
  def test_find_page_draws_every_district_linked_to_its_member
    pages = build
    html = pages.fetch("/find/index.html")
    assert_equal 435, html.scan(" data-seat=").size
    # district-map.js calls the zoom map-zoom.js defines, so it has to load second.
    assert_operator html.index("/assets/js/map-zoom.js"), :<, html.index("/assets/js/district-map.js")
    assert_match(%r{<a href="/members/Z000001/" tabindex="-1" data-seat="AL-4"><path d="M[^"]+"/><title>Alabama, 4th District: Jane &quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe \(R\)</title></a>}, html)
    assert_includes html, '<a href="/members/?state=AL" tabindex="-1" data-seat="AL-1">'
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

# A member's sponsored list is null until first fetched (no section; a fetch
# can fail), then [] (an empty section) or the bills introduced in their last Congress.
class MemberSponsoredTest < Minitest::Test
  include SiteBuild

  # The member page's sponsored section, or nil when there is none.
  def section(sponsored)
    files = { "Z000001" => { "sponsored" => sponsored, "cosponsored" => [] } }
    @page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
            .fetch("/members/Z000001/index.html")
    @page[%r{<section aria-labelledby="bills-h".*?</section>}m]
  end

  def test_no_section_until_the_list_is_fetched
    assert_nil section(nil)
    assert_includes @page, '<section aria-labelledby="cosponsored-h"'
  end

  def test_an_empty_list_says_none
    s = section([])
    assert_includes s, "0 in the 119th Congress"
    assert_includes s, "No bills or resolutions introduced in the 119th Congress."
  end
end

# A member's cosponsored list is null until first fetched (no section), then
# [] (an empty section) or the bills cosponsored in their last Congress.
class MemberCosponsoredTest < Minitest::Test
  include SiteBuild

  BILL = {
    "measure_label" => "S. 7", "title" => "A bill to rename a post office", "introduced_date" => "2025-02-01",
    "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/senate-bill/7",
    "latest_action_date" => "2025-03-04", "latest_action_text" => "Read twice and referred to committee.",
    "latest_vote_id" => "h119-1-0001"
  }.freeze

  # The member page's cosponsored section, or nil when there is none.
  def section(cosponsored)
    files = { "Z000001" => { "sponsored" => [], "cosponsored" => cosponsored } }
    @page = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
            .fetch("/members/Z000001/index.html")
    @page[%r{<section aria-labelledby="cosponsored-h".*?</section>}m]
  end

  # The bill titles in a section, in order.
  def titles(html)
    html.scan(%r{<a class="t headline-link"[^>]*>([^<]*)</a>}).flatten
  end

  def test_no_section_until_the_list_is_fetched
    assert_nil section(nil)
    # The page itself rendered, with the sections around the missing one.
    assert_includes @page, '<section aria-labelledby="bills-h"'
    assert_includes @page, '<section aria-labelledby="activity-h"'
  end

  def test_an_empty_list_says_none
    s = section([])
    assert_includes s, "Bills cosponsored"
    assert_includes s, "0 in the 119th Congress"
    assert_includes s, "No bills or resolutions cosponsored in the 119th Congress."
  end

  def test_bills_are_listed_with_their_latest_action_and_vote
    s = section([BILL])
    assert_includes s, "1 in the 119th Congress"
    assert_includes s, "S. 7 · Introduced Feb. 1, 2025"
    assert_includes s, %(<a class="t headline-link" href="#{BILL["congress_gov_url"]}">A bill to rename a post office</a>)
    assert_includes s, "Latest action, March 4, 2025: Read twice and referred to committee."
    assert_includes s, 'href="/votes/119/house/1/1/">Recorded vote →</a>'
    refute_includes s, "No bills or resolutions cosponsored"
    refute_includes s, "Show all"
  end

  # A bill's sponsor, when known and a member on the site, shows with a portrait; an
  # unknown or unlisted sponsor leaves the row without the line.
  def test_a_bills_sponsor_shows_with_a_portrait
    sponsor = EscapingTest::MEMBER.merge("bioguide_id" => "Z000002", "official_full_name" => "Sam Roe",
                                         "first_name" => "Sam", "last_name" => "Roe")
    bills = [BILL.merge("sponsor_bioguide_id" => "Z000002"),
             BILL.merge("title" => "Unknown sponsor", "sponsor_bioguide_id" => nil),
             BILL.merge("title" => "Unlisted sponsor", "sponsor_bioguide_id" => "Z999999")]
    files = { "Z000001" => { "sponsored" => [], "cosponsored" => bills } }
    page = build_site([EscapingTest::MEMBER, sponsor], [[EscapingTest::VOTE, EscapingTest::DOC]], member_files: files)
           .fetch("/members/Z000001/index.html")
    s = page[%r{<section aria-labelledby="cosponsored-h".*?</section>}m]
    assert_equal 1, s.scan("Introduced by").size
    assert_includes s, %(Introduced by <a class="link" href="/members/Z000002/">Sam Roe</a>)
    assert_includes s, "congress/225x275/Z000002.jpg"
    assert_includes s, '<span class="initials" aria-hidden="true" data-pagefind-ignore>SR</span>'
  end

  # The first five show; the rest go under "Show all".
  def test_more_than_five_bills_fold_the_rest_under_show_all
    bills = (1..6).map { |n| BILL.merge("measure_label" => "S. #{n}", "title" => "Bill #{n}") }
    s = section(bills)
    assert_includes s, "6 in the 119th Congress"
    parts = s.split("<summary")
    assert_equal 2, parts.size
    shown, folded = parts
    assert_equal (1..5).map { |n| "Bill #{n}" }, titles(shown)
    assert_includes folded, "Show all 6</summary>"
    assert_equal ["Bill 6"], titles(folded)
  end

  def test_exactly_five_bills_all_show_with_no_show_all
    s = section((1..5).map { |n| BILL.merge("measure_label" => "S. #{n}", "title" => "Bill #{n}") })
    assert_includes s, "5 in the 119th Congress"
    assert_equal (1..5).map { |n| "Bill #{n}" }, titles(s)
    refute_includes s, "<summary"
    refute_includes s, "Show all"
  end

  def test_a_bill_with_no_dates_action_or_vote_shows_only_its_label_and_title
    bare = BILL.merge("introduced_date" => nil, "latest_action_date" => nil, "latest_action_text" => nil,
                      "latest_vote_id" => nil)
    s = section([bare])
    assert_includes s, %(<span class="kicker muted nums">S. 7</span>)
    assert_equal ["A bill to rename a post office"], titles(s)
    refute_includes s, "Introduced"
    refute_includes s, "Latest action"
    refute_includes s, "Recorded vote"
  end

  def test_titles_and_labels_are_escaped
    s = section([BILL.merge("measure_label" => "S. <7>", "title" => %q(A "bill" <b>to</b> & 'rename'))])
    assert_includes s, "S. &lt;7&gt;"
    assert_equal ["A &quot;bill&quot; &lt;b&gt;to&lt;/b&gt; &amp; &#39;rename&#39;"], titles(s)
    refute_includes s, "<b>to</b>"
  end
end

# Member bill lists come one group per fetched Congress; a page shows the
# member's last Congress.
class CongressBillsTest < Minitest::Test
  LISTS = [{ "congress" => 120, "bills" => [{ "bill_id" => "120-hr-2" }] },
           { "congress" => 119, "bills" => [{ "bill_id" => "119-hr-1" }] }].freeze

  def test_picks_the_congress_group
    assert_equal [{ "bill_id" => "119-hr-1" }], Yan.congress_bills(LISTS, 119)
    assert_equal [{ "bill_id" => "120-hr-2" }], Yan.congress_bills(LISTS, 120)
  end

  def test_a_congress_not_fetched_or_no_lists_is_nil
    assert_nil Yan.congress_bills(LISTS, 118)
    assert_nil Yan.congress_bills(nil, 119)
  end

  # Exported before lists were grouped: one Congress's bills as a plain list.
  def test_an_ungrouped_list_is_returned_as_is
    assert_equal [{ "bill_id" => "119-hr-1" }], Yan.congress_bills([{ "bill_id" => "119-hr-1" }], 119)
    assert_equal [], Yan.congress_bills([], 119)
  end

  def test_earlier_groups_are_every_other_congress_newest_first
    lists = [LISTS[1], { "congress" => 118, "bills" => [] }, LISTS[0]]
    assert_equal [119, 118], Yan.earlier_congress_bills(lists, 120).map { |g| g["congress"] }
    assert_equal [120, 118], Yan.earlier_congress_bills(lists, 119).map { |g| g["congress"] }
    assert_equal [], Yan.earlier_congress_bills(nil, 120)
    assert_equal [], Yan.earlier_congress_bills([{ "bill_id" => "119-hr-1" }], 120)
  end
end

# A member page across Congresses: stats, term line and bill lists name the
# member's last Congress (not the site's), with earlier Congresses below.
class MemberCongressesTest < Minitest::Test
  include SiteBuild

  STATS_119 = { "roll_calls" => 685, "votes_cast" => 665, "missed_votes" => 20, "missed_votes_pct" => 2.9,
                "party_majority_votes" => 662, "with_party_majority_pct" => 98.0 }.freeze
  CONGRESS_119 = STATS_119.merge("congress" => 119, "served_from" => "2025-01-03", "served_to" => "2027-01-03").freeze
  BILL = MemberCosponsoredTest::BILL

  def page(member, files = { "sponsored" => [], "cosponsored" => [] })
    @site = build_site([EscapingTest::MEMBER.merge(member)], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       member_files: { "Z000001" => files })
    @site.fetch("/members/Z000001/index.html")
  end

  def section(html, id)
    html[%r{<section aria-labelledby="#{id}".*?</section>}m]
  end

  # A returning member from Jan. 3 until their chamber's first 120th roll call.
  def test_a_last_congress_with_no_roll_calls_yet_shows_earlier_congresses
    html = page("last_congress" => 120, "served_from" => "2027-01-03", "served_to" => "2029-01-03",
                "congresses" => [{ "congress" => 120, "served_from" => "2027-01-03", "roll_calls" => nil },
                                 CONGRESS_119])
    s = section(html, "stats-h")
    assert_includes s, ">120th Congress</h2>"
    assert_includes s, "No roll calls yet in the 120th Congress."
    refute_includes s, '<div class="tiles'
    assert_includes s, "<th scope=\"row\">119th</th><td class=\"r\" style=\"white-space: nowrap\">665 of 685</td><td class=\"r\">2.9%</td><td class=\"r\">98.0%</td>"
    assert_includes html, "In office in the 120th Congress since Jan. 3, 2027"
    refute_includes html, "this Congress"
  end

  # A returning member on a 120th roll call before congress-legislators lists their new term.
  def test_a_last_congress_with_roll_calls_but_no_term_dates
    html = page(STATS_119.merge("last_congress" => 120, "served_in_congress" => false,
                                "served_from" => nil, "served_to" => nil,
                                "congresses" => [STATS_119.merge("congress" => 120), CONGRESS_119]))
    s = section(html, "stats-h")
    assert_includes s, ">120th Congress</h2>"
    assert_includes s, '<div class="tiles'
    assert_includes s, "<th scope=\"row\">119th</th>"
    refute_includes s, "<th scope=\"row\">120th</th>"
    refute_includes html, "In office in the"
    refute_includes html, "Former member"
  end

  def test_a_member_with_one_congress_has_tiles_and_no_table
    s = section(page(STATS_119.merge("congresses" => [CONGRESS_119])), "stats-h")
    assert_includes s, ">119th Congress</h2>"
    assert_includes s, '<div class="tiles'
    refute_includes s, "Earlier Congresses"
  end

  def test_a_former_member_reads_as_former_with_their_last_congress
    html = page(STATS_119.merge("is_current" => false, "served_from" => "2025-01-03", "served_to" => "2025-05-21",
                                "congresses" => [CONGRESS_119]))
    assert_includes html, "Former member · Served in the 119th Congress Jan. 3, 2025–May 21, 2025"
    assert_includes section(html, "stats-h"), ">119th Congress</h2>"
    refute_includes html, "In office"
  end

  # The 120th's lists aren't fetched yet; the 119th's go in collapsed sections.
  def test_last_congress_120_with_only_a_119th_list
    files = { "sponsored" => [{ "congress" => 119, "bills" => [BILL] }],
              "cosponsored" => [{ "congress" => 119, "bills" => [] }] }
    html = page(STATS_119.merge("last_congress" => 120, "congresses" => [CONGRESS_119]), files)
    s = section(html, "bills-h")
    assert_includes s, %(<summary class="small nums">119th Congress (1)</summary>)
    assert_includes s, ">A bill to rename a post office</a>"
    assert_includes s, 'href="/votes/119/house/1/1/">Recorded vote →</a>'
    refute_includes s, "in the 120th Congress"
    c = section(html, "cosponsored-h")
    assert_includes c, "119th Congress (0)</summary>"
    assert_includes c, "No bills or resolutions cosponsored in the 119th Congress."
    refute_includes html, "this Congress"
  end

  def test_earlier_lists_follow_the_last_congress_list
    files = { "sponsored" => [{ "congress" => 120, "bills" => [BILL.merge("title" => "New bill")] },
                              { "congress" => 119, "bills" => [BILL] }],
              "cosponsored" => [] }
    s = section(page({ "last_congress" => 120 }, files), "bills-h")
    assert_includes s, "1 in the 120th Congress"
    assert_operator s.index("New bill"), :<, s.index("119th Congress (1)")
  end

  # Exports from before per-Congress stats: no last_congress or congresses.
  def test_an_older_export_reads_as_meta_congress
    s = section(page(STATS_119.merge("last_congress" => nil)), "stats-h")
    assert_includes s, ">119th Congress</h2>"
    refute_includes s, "Earlier Congresses"
  end

  def test_directory_lists_former_members_hidden_until_chosen
    former = EscapingTest::MEMBER.merge("bioguide_id" => "F000001", "official_full_name" => "Fay Former",
                                        "is_current" => false, "served_to" => "2025-05-21")
    delegate = former.merge("bioguide_id" => "D000001", "official_full_name" => "Dee Delegate", "state" => "GU",
                            "is_voting_member" => false)
    positions = { "Z000001" => "Nay", "F000001" => "Yea", "D000001" => "Yea" }
    vote = [EscapingTest::VOTE, EscapingTest::DOC.merge("positions" => positions)]
    html = build_site([EscapingTest::MEMBER, former, delegate], [vote]).fetch("/members/index.html")
    refute_includes html, "Dee Delegate"
    rows = html.scan(%r{<li data-row data-status="(\w+)".*?</li>}m).flatten
    assert_equal %w[current former], rows
    assert_match %r{<li data-row data-status="former"[^>]* hidden>.*?Fay Former.*?Served until May 21, 2025}m, html
    assert_includes html, %(<option value="current" selected>Current members</option><option value="former">Former members</option>)
    assert_includes html, 'data-count-of="status"'
  end
end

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
    "/activity/index.html" => "/explore/", "/keep-up/index.html" => "/board/",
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

  def test_masthead_and_footer_link_to_the_schedule_and_activity_and_mark_the_current_page
    pages = build
    assert_empty CURRENT.keys - pages.keys
    pages.except(*BARE).each do |path, html|
      nav = html[%r{<nav class="mainnav" aria-label="Main">(.*?)</nav>}m, 1]
      refute_nil nav, "#{path}: no main nav"
      assert_equal %w[/votes/ /members/ /schedule/ /how/ /explore/ /board/], nav.scan(/<a href="([^"]+)"/).flatten, path
      assert_equal [current_nav(path)].compact, nav.scan(/<a href="([^"]+)" aria-current="page">/).flatten, path
      assert_includes html[%r{<footer.*</footer>}m].to_s, '<a href="/schedule/">Schedule</a>', path
      assert_includes html[%r{<footer.*</footer>}m].to_s, '<a href="/activity/">Congress so far</a>', path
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

  # The find row comes first, ahead of <main>, so the chamber tabs never hide
  # it; "New to roll calls?" lists the /how/ hub's Start here pages in order,
  # and Explore lists its votes and bills pages, each by its own title.
  def test_home_blocks_link_find_start_here_and_explore
    html = build.fetch("/index.html")
    assert_operator html.index('<div class="wrap findrow">'), :<, html.index('<main id="main"')
    start = html[%r{<section class="new-here".*?</section>}m]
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

  # The footer's groups follow the main nav's sections, then About.
  def test_footer_groups
    footer = build.fetch("/index.html")[%r{<footer.*</footer>}m]
    assert_equal ["What's happening", "Your members", "How it works", "Explore", "About"],
                 footer.scan(%r{<p class="kicker" id="foot-\w+">([^<]+)</p>}).flatten
    links = ->(id) { footer[%r{<ul aria-labelledby="foot-#{id}">.*?</ul>}m].scan(/href="([^"]+)"/).flatten }
    assert_equal %w[/votes/ /votes/laws/ /schedule/ /notes/ /watch/ /board/ /keep-up/], links.("happening")
    assert_equal %w[/find/ /members/ /committees/], links.("members")
    assert_equal %w[/explore/ /activity/ /policy-areas/ /bills/ /supreme-court/ /data/], links.("explore")
    assert_equal "/about/", links.("about").first
  end

  # The /how/ and /explore/ hubs link each page under them with that page's
  # own title and description; every explainer is on /how/.
  def test_hubs_list_their_pages
    pages = build
    hub = ->(path) { pages.fetch(path)[%r{<div class="prose">.*</div>}m].scan(%r{<li><a href="([^"]+)">([^<]+)</a>\s*<p>([^<]*)</p></li>}) }
    how = hub.("/how/index.html")
    assert_equal %w[/how/bills/ /how/voting/ /how/house-and-senate/ /how/dictionary/], how.first(4).map(&:first)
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

  # A new "How it works" page has to be added to the footer's list.
  def test_footer_links_every_how_it_works_page_and_its_links_resolve
    pages = build
    footer = pages.fetch("/index.html")[%r{<footer.*</footer>}m]
    links = footer.scan(/href="(\/[^"]*)"/).flatten
    # The dictionary's term pages (/how/dictionary/{key}/) are reached from the dictionary.
    how = pages.keys.grep(%r{\A/how/}).grep_v(%r{\A/how/dictionary/[^/]+/}).map { |path| path.delete_suffix("index.html") }
    refute_empty how
    assert_equal how.sort, links.grep(%r{\A/how/}).sort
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
    # Tally and By party stay out of the index; the heading beside them is indexed.
    assert_includes vote, %(<section class="tally" aria-labelledby="tally-h" data-pagefind-ignore>)
    assert_includes vote, %(<section class="tally by-party" aria-labelledby="party-h" data-pagefind-ignore>)
    assert_includes vote, %(<div class="vote-top">\n    <section class="vote-head">)
    # The result title, escaped once (the measure title holds " < > ' &).
    assert_includes vote, 'data-title="On Passage: A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office (House, Jan. 3, 2025)"'
    assert_includes body.("/members/Z000001/index.html"), %(aria-labelledby="activity-h" class="activity" style="display: flex; flex-direction: column; gap: 12px" data-activity data-shown="4" data-pagefind-ignore>)

    pages.each do |path, html|
      has_box = html.include?(%(<form class="sitesearch" action="/search/" method="get" role="search">\n      <label for="site-q"))
      assert_equal !(%w[/search/index.html /404.html] + BARE).include?(path), has_box, path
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
      refute_nil meta.(html, "og:title"), path
      assert_equal meta.(html, "description"), meta.(html, "og:description"), path
    end
    assert File.exist?(File.join(SOURCE, "assets/brand/social/og-card-1200x630.png"))

    vote = pages.fetch("/votes/119/house/1/1/index.html")
    assert_equal "A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office", meta.(vote, "og:title")
    assert_equal "House roll call 1, Jan. 3, 2025. Passage: Passed, 0 Yea · 1 Nay.", meta.(vote, "og:description")
    assert_equal "https://yeasandnaysdata.com/votes/119/house/1/1/", meta.(vote, "og:url")
    assert_equal "About &amp; methodology", meta.(pages.fetch("/about/index.html"), "og:title")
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
  # Bluesky account; linked from the footer (Floor column) and About.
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

class DistrictMapTest < Minitest::Test
  MAP = { "width" => 100, "height" => 60, "borders" => "M0 0l1 1",
          "districts" => [{ "state" => "WY", "district" => 0, "d" => "M1 1l1 0 0 1z" },
                          { "state" => "KY", "district" => 4, "d" => "M2 2l1 0 0 1z",
                            "places" => %w[Lexington Frankfort], "more_places" => 3 },
                          { "state" => "KY", "district" => 5, "d" => "M3 3l1 0 0 1z" }] }.freeze

  def member(id, chamber, state, district = nil, name: id, current: true)
    { "bioguide_id" => id, "name" => name, "url" => "/members/#{id}/", "party" => "R", "chamber" => chamber,
      "state" => state, "district" => district, "is_current" => current, "is_voting_member" => true }
  end

  def map(members = [])
    Yan.district_map(MAP, members)
  end

  def test_each_district_gets_its_current_representative_and_state_senators
    members = [member("H1", "house", "KY", 4), member("H0", "house", "KY", 4, current: false),
               member("S1", "senate", "KY"), member("S2", "senate", "KY"), member("W1", "house", "WY", 0)]
    m = map(members)
    assert_equal %w[WY KY-4 KY-5], m["districts"].map { |d| d["seat"] }
    ky4 = m["districts"][1]
    assert_equal ["Kentucky, 4th District", "H1", "/members/H1/"], ky4.values_at("where", "rep_name", "url")
    people = JSON.parse(m["people_json"])
    assert_equal({ "name" => "H1", "id" => "H1", "party" => "R" }, people["KY-4"]["rep"])
    assert_equal %w[S1 S2], people["KY-4"]["senators"].map { |s| s["name"] }
    assert_equal ["Wyoming, At Large", "W1"], [people["WY"]["where"], people["WY"]["rep"]["name"]]
    assert_equal [%w[Lexington Frankfort], 3], people["KY-4"].values_at("places", "more_places")
    assert_equal [[], 0], people["WY"].values_at("places", "more_places")
  end

  def test_a_vacant_seat_links_to_the_state_list
    ky5 = map["districts"][2]
    assert_nil ky5["rep_name"]
    assert_equal "/members/?state=KY", ky5["url"]
    assert_nil JSON.parse(map["people_json"])["KY-5"]["rep"]
  end

  def test_names_cannot_close_the_script_tag
    json = map([member("H1", "house", "KY", 4, name: "</script><b>")])["people_json"]
    refute_includes json, "<"
    assert_equal "</script><b>", JSON.parse(json)["KY-4"]["rep"]["name"]
  end

  def test_no_map_for_the_congress
    assert_nil Yan.district_map(nil, [])
  end

  # Both committed maps: the 50 states' 435 seats, numbered as the member data numbers them.
  def test_committed_maps_have_every_seat
    %w[119 120].each do |congress|
      doc = JSON.parse(File.read(File.expand_path("../_maps/#{congress}.json", __dir__)))
      seats = doc["districts"].map { |d| [d["state"], d["district"]] }
      assert_equal 435, seats.uniq.size, congress
      assert_equal 50, seats.map(&:first).uniq.size, congress
      assert(seats.select { |_, n| n.zero? }.all? { |s, _| %w[AK DE ND SD VT WY].include?(s) }, congress)
      assert(doc["districts"].all? { |d| d["d"].start_with?("M") }, congress)
    end
  end

  # The vote pages' maps (scripts/build_vote_map.py) cover the same seats, keyed
  # by the seat codes Yan.state_map uses, and every state.
  def test_committed_vote_maps_match_the_district_maps
    %w[119 120].each do |congress|
      src = JSON.parse(File.read(File.expand_path("../_maps/#{congress}.json", __dir__)))
      doc = JSON.parse(File.read(File.expand_path("../assets/maps/#{congress}.json", __dir__)))
      seats = src["districts"].map { |d| Yan.seat("chamber" => "house", "state" => d["state"], "district" => d["district"]) }
      assert_equal seats.sort, doc["districts"].keys.sort, congress
      assert_equal (Yan::STATE_NAMES.keys - Yan::TERRITORIES).sort, doc["states"].keys.sort, congress
      assert([*doc["districts"].values, *doc["states"].values].all? { |d| d.start_with?("M") }, congress)
    end
  end
end

class MemberMapTest < Minitest::Test
  def square(x, y, s)
    "M#{x} #{y}l#{s} 0 0 #{s} -#{s} 0z"
  end

  # KY-4 and KY-5 side by side, Ohio's at-large seat north of them, and Hawaii's
  # inset just south (close enough to fall in a Kentucky view).
  MAP = {
    "width" => 9750, "height" => 6100,
    "districts" => [
      { "state" => "KY", "district" => 4, "d" => "M1000 1000l100 0 0 100 -100 0z", "places" => %w[Lexington], "more_places" => 2 },
      { "state" => "KY", "district" => 5, "d" => "M1100 1000l100 0 0 100 -100 0z" },
      { "state" => "OH", "district" => 0, "d" => "M1000 900l200 0 0 100 -200 0z" },
      { "state" => "HI", "district" => 1, "d" => "M1000 1150l50 0 0 30 -50 0z" },
    ],
    "cities" => [
      { "name" => "Lex", "x" => 1050, "y" => 1050, "tier" => 2 },
      { "name" => "Nearby", "x" => 1055, "y" => 1052, "tier" => 3 },  # crowds Lex: left out
      { "name" => "Pike", "x" => 1150, "y" => 1050, "tier" => 1 },
      { "name" => "Ohioville", "x" => 1050, "y" => 950, "tier" => 1 }, # another state: left out
    ],
  }.freeze

  def member(chamber, state, district = nil, current: true, voting: true)
    { "chamber" => chamber, "state" => state, "district" => district, "is_current" => current, "is_voting_member" => voting }
  end

  def index
    @index ||= Yan.member_map_index(MAP)
  end

  def test_path_rings_are_absolute_points
    assert_equal [[[1.0, 2.0], [4.0, 2.0], [4.0, 6.0]], [[0.0, 0.0], [1.0, 1.0]]], Yan.path_rings("M1 2l3 0 0 4zM0 0l1 1z")
  end

  def test_point_in_rings_counts_a_hole_as_outside
    rings = Yan.path_rings("#{square(0, 0, 10)}#{square(3, 3, 4)}")
    assert Yan.point_in_rings?(1, 1, rings)
    refute Yan.point_in_rings?(5, 5, rings)
    refute Yan.point_in_rings?(11, 5, rings)
  end

  # The triangle's hypotenuse is its closing edge ("z"), which a point's
  # rightward ray crosses.
  def test_point_in_rings_counts_the_closing_edge
    rings = Yan.path_rings("M0 0l10 0 0 10z")
    assert Yan.point_in_rings?(8, 2, rings)
    refute Yan.point_in_rings?(2, 8, rings)
  end

  # On the committed maps, cities near a district's closing edge land in the right seat.
  def test_committed_map_cities_are_in_their_districts
    map = JSON.parse(File.read(File.expand_path("../_maps/119.json", __dir__)))
    seats = Yan.member_map_index(map)["cities"].to_h { |c| [c["name"], c["seat"]] }
    assert_equal({ "New Orleans" => "LA-2", "Pearland" => "TX-22" }, seats.slice("New Orleans", "Pearland"))
  end

  # A label that would run past the view's right edge is left out; one drawn
  # left of its dot ("side": "left") is kept there.
  def test_labels_that_would_run_off_the_map_are_left_out
    map = MAP.merge("cities" => [{ "name" => "A long name for a place", "x" => 1180, "y" => 1050, "tier" => 1 },
                                 { "name" => "A long name for a place", "x" => 1180, "y" => 1080, "tier" => 1, "side" => "left" }])
    cities = Yan.member_map(member("house", "KY", 4), Yan.member_map_index(map))["cities"]
    assert_equal [["A long name for a place", 1080]], cities.map { |c| [c["name"], c["y"]] }
  end

  def test_cities_get_the_seat_they_are_in
    assert_equal ["KY-4", "KY-5", "OH"], index["cities"].values_at(0, 2, 3).map { |c| c["seat"] }
  end

  def test_a_representative_gets_their_district_marked_among_neighbors
    m = Yan.member_map(member("house", "KY", 4), index)
    assert_equal({ "Kentucky, 4th District" => "on", "Kentucky, 5th District" => "own", "Ohio, At Large" => "other" },
                 m["districts"].to_h { |d| [d["where"], d["class"]] })
    assert_equal [["Pike", false], ["Lex", true]], m["cities"].map { |c| [c["name"], c["in"]] }
    assert_equal [%w[Lexington], 2], m.values_at("places", "more_places")
    # A 100-unit district grows to the smallest view, around its center.
    assert_equal "900.0 960.0 300 180.0", m["view_box"]
  end

  def test_a_senator_gets_the_whole_state_marked
    m = Yan.member_map(member("senate", "KY"), index)
    assert_equal %w[on on other], m["districts"].map { |d| d["class"] }
    assert(m["cities"].all? { |c| c["in"] })
    assert_equal [[], 0], m.values_at("places", "more_places")
  end

  def test_an_inset_state_has_no_neighbors_and_is_no_ones
    refute_includes Yan.member_map(member("senate", "KY"), index)["districts"].map { |d| d["where"] }, "Hawaii, 1st District"
    assert_equal ["Hawaii, 1st District"], Yan.member_map(member("house", "HI", 1), index)["districts"].map { |d| d["where"] }
  end

  def test_no_map_for_former_members_delegates_or_unmapped_seats
    assert_nil Yan.member_map(member("house", "KY", 4, current: false), index)
    assert_nil Yan.member_map(member("house", "DC", 0, voting: false), index)
    assert_nil Yan.member_map(member("house", "KY", 9), index)
    assert_nil Yan.member_map(member("house", "KY", 4), nil)
    assert_nil Yan.member_map_index(nil)
  end
end

class PartyGridTest < Minitest::Test
  WORDS = { "yes" => "Yea", "no" => "Nay" }.freeze

  def party(p, yes: 0, no: 0, present: 0, not_voting: 0)
    { "party" => p, "name" => Yan::PARTY_NAMES[p], "yes" => yes, "no" => no, "present" => present,
      "not_voting" => not_voting, "other" => 0 }
  end

  def test_positions_fill_rows_in_order_yea_nay_present_not_voting
    g = Yan.party_grid([party("R", yes: 24, no: 2, not_voting: 1)], WORDS).first
    assert_equal [["yea", "Yea", 24], ["nay", "Nay", 2], ["nv", "Not Voting", 1]],
                 g["runs"].map { |r| r.values_at("mark", "label", "count") }
    nay = g["runs"][1]["cells"]
    assert_equal({ "x" => 24 * 12, "y" => 0 }, nay[0]) # last square of the first row
    assert_equal({ "x" => 0, "y" => 12 }, nay[1])       # wraps to the second row
    assert_equal [25 * 12 - 2, 2 * 12 - 2], g.values_at("width", "height")
  end

  def test_a_short_block_is_only_as_wide_as_its_squares
    g = Yan.party_grid([party("I", yes: 2)], WORDS).first
    assert_equal [22, 10], g.values_at("width", "height")
  end

  def test_rows_can_be_narrower
    g = Yan.party_grid([party("R", yes: 15)], WORDS, 14).first
    assert_equal({ "x" => 0, "y" => 12 }, g["runs"][0]["cells"][14]) # the 15th square starts row two
    assert_equal [14 * 12 - 2, 2 * 12 - 2], g.values_at("width", "height")
  end

  def test_board_senate_grid_puts_one_row_blocks_after_the_others
    by_party = [party("D", yes: 47), party("I", no: 2), party("R", yes: 1, no: 50)]
    grid = Yan.board_senate_grid(by_party, WORDS)
    assert_equal %w[D R I], grid.map { |g| g["party"] }
    assert_equal [4 * 12 - 2] * 2, grid.first(2).map { |g| g["height"] } # 14 to a row
  end

  def test_parties_with_no_members_recorded_are_left_out
    assert_equal ["D"], Yan.party_grid([party("D", no: 1), party("I")], WORDS).map { |g| g["party"] }
  end

  def test_no_grid_for_a_vote_by_candidate
    doc = { "positions" => { "A000001" => "Jeffries", "B000001" => "Johnson" },
            "party_totals" => { "D" => { "other" => 1 }, "R" => { "other" => 1 } },
            "against_party_majority" => [], "caucus_majority_position" => {}, "summary" => nil }
    assert_equal [], Yan.vote_view({}, doc, {})["party_grid"]
  end
end

class StateMapTest < Minitest::Test
  WORDS = { "yes" => "Aye", "no" => "No" }.freeze
  MEMBERS = {
    "A1" => { "official_full_name" => "Ann Able", "last_name" => "Able", "party" => "D", "chamber" => "house", "state" => "CA", "district" => 12 },
    "A2" => { "official_full_name" => "Bo Bell", "last_name" => "Bell", "party" => "R", "chamber" => "house", "state" => "WY", "district" => 0 },
    "A3" => { "official_full_name" => "Cy <Cole>", "last_name" => "Cole", "party" => "R", "chamber" => "house", "state" => "CA", "district" => 3 },
    "B1" => { "official_full_name" => "Di Dee", "last_name" => "Dee", "party" => "D", "chamber" => "house", "state" => "PR", "district" => 0 },
    "S1" => { "official_full_name" => "Ed Zee", "last_name" => "Zee", "party" => "R", "chamber" => "senate", "state" => "KY" },
    "S2" => { "official_full_name" => "Flo Ash", "last_name" => "Ash", "party" => "D", "chamber" => "senate", "state" => "KY" }
  }.freeze

  def seats(map)
    JSON.parse(map["seats_json"])
  end

  def test_house_seats_by_district_with_names_in_the_title
    map = Yan.state_map("house", { "A1" => "Aye", "A2" => "Not Voting", "A3" => "No" }, MEMBERS, WORDS)
    assert_equal({ "marks" => ["yea"], "title" => "California, 12th District: Ann Able (D), Aye" }, seats(map)["CA-12"])
    assert_equal({ "marks" => ["nv"], "title" => "Wyoming, At Large: Bo Bell (R), Not Voting" }, seats(map)["WY"])
    assert_equal "house", map["chamber"]
  end

  # S1's record is a senator's (their latest seat); the vote file gives the House seat held then.
  def test_a_member_now_in_the_senate_is_mapped_by_the_seat_held_then
    doc = { "members_as_of_vote" => { "S1" => { "chamber" => "house", "state" => "KY", "district" => 4, "party" => "D", "caucus_party" => "D" } } }
    map = Yan.state_map("house", { "A1" => "Aye", "S1" => "No" }, Yan.members_as_of(doc, MEMBERS), WORDS)
    assert_equal "Kentucky, 4th District: Ed Zee (D), No", seats(map)["KY-4"]["title"]
    assert_equal 0, map["unmapped"]
    assert_equal "senate", MEMBERS["S1"]["chamber"]
  end

  def test_a_senator_with_no_house_seat_on_record_stays_off_a_house_map_but_in_the_table
    map = Yan.state_map("house", { "A1" => "Aye", "S1" => "No" }, Yan.members_as_of({}, MEMBERS), WORDS)
    assert_equal ["CA-12"], seats(map).keys
    assert_equal 1, map["unmapped"]
    assert_equal ["California", "Kentucky"], map["table"].map { |r| r["name"] }
  end

  def test_senate_seats_by_state_in_last_name_order
    map = Yan.state_map("senate", { "S1" => "Guilty", "S2" => "Present" }, MEMBERS, { "yes" => "Guilty", "no" => "Not Guilty" })
    assert_equal({ "marks" => %w[present yea], "title" => "Kentucky: Flo Ash (D), Present; Ed Zee (R), Guilty" },
                 seats(map)["KY"])
    assert_equal [{ "name" => "Kentucky", "yes" => 1, "no" => 0, "present" => 1, "not_voting" => 0 }], map["table"]
  end

  def test_territories_and_unknown_states_are_off_the_map_but_territories_are_in_the_table
    map = Yan.state_map("house", { "A1" => "Aye", "B1" => "Aye", "Z9" => "No" }, MEMBERS, WORDS)
    assert_equal ["CA-12"], seats(map).keys
    assert_equal 2, map["unmapped"]
    assert_equal ["California", "Puerto Rico"], map["table"].map { |r| r["name"] }
  end

  def test_names_cannot_close_the_script_tag
    map = Yan.state_map("house", { "A3" => "No" }, MEMBERS, WORDS)
    refute_includes map["seats_json"], "<"
    assert_equal "California, 3rd District: Cy <Cole> (R), No", seats(map)["CA-3"]["title"]
  end

  def test_no_map_without_positions_or_for_a_vote_by_candidate
    assert_nil Yan.state_map("house", {}, MEMBERS, WORDS)
    doc = { "positions" => { "A1" => "Jeffries" }, "party_totals" => { "D" => { "other" => 1 } },
            "against_party_majority" => [], "caucus_majority_position" => {}, "summary" => nil }
    assert_nil Yan.vote_view({ "chamber" => "house" }, doc, MEMBERS)["state_map"]
  end
end

class ResultLabelTest < Minitest::Test
  JOHNSON = { "bioguide_id" => "J000299", "official_full_name" => "Mike Johnson", "party" => "R",
              "chamber" => "house", "state" => "LA", "district" => 4 }.freeze

  def speaker(id)
    { "question" => "Election of the Speaker", "result" => "Johnson (LA)", "result_bioguide_id" => id }
  end

  def test_a_speaker_election_names_the_member_with_the_most_votes
    assert_equal "Most votes: Mike Johnson (R-LA-4)", Yan.result_label(speaker("J000299"), { "J000299" => JOHNSON })
  end

  # No match in dbt, or a member missing from members.json: the Clerk's text.
  def test_an_unmatched_speaker_result_stays_as_recorded
    assert_equal "Johnson (LA)", Yan.result_label(speaker(nil), { "J000299" => JOHNSON })
    assert_equal "Johnson (LA)", Yan.result_label(speaker("J000299"))
  end

  def test_a_bare_house_result_is_tied_to_its_question
    assert_equal "Motion to Refer: Passed", Yan.result_label({ "question" => "On Motion to Refer", "result" => "Passed" })
    assert_equal "Nomination Confirmed", Yan.result_label({ "question" => "On the Nomination", "result" => "Nomination Confirmed" })
  end

  def test_an_at_large_or_senate_seat_is_the_state_alone
    wy = JOHNSON.merge("bioguide_id" => "W000001", "official_full_name" => "Wy Member", "state" => "WY", "district" => 0)
    ky = JOHNSON.merge("bioguide_id" => "K000001", "official_full_name" => "Ky Member", "chamber" => "senate", "state" => "KY",
                       "district" => nil)
    assert_equal "Most votes: Wy Member (R-WY)", Yan.result_label(speaker("W000001"), { "W000001" => wy })
    assert_equal "Most votes: Ky Member (R-KY)", Yan.result_label(speaker("K000001"), { "K000001" => ky })
  end

  # Senate results already name their subject, so they read as recorded.
  def test_a_senate_result_stays_as_recorded
    v = { "chamber" => "senate", "question" => "On the Cloture Motion", "result" => "Cloture Motion Agreed to" }
    assert_equal "Cloture Motion Agreed to", Yan.result_label(v, { "J000299" => JOHNSON })
  end
end

# The site build's re-check of CRS summary HTML (the build test above covers
# hostile tags and attributes end to end).
class SummaryHtmlTest < Minitest::Test
  def test_balanced_allowed_tags_pass_unchanged
    html = "<p>One <em>two</em><br>three</p><ol><li><b>a</b><sub>2</sub></li></ol>"
    assert_equal html, Yan.summary_html(html)
  end

  def test_tags_left_open_are_closed_at_the_end
    assert_equal "<ul><li>one</li></ul>", Yan.summary_html("<ul><li>one")
    assert_equal "<p>a <strong>b</strong></p>", Yan.summary_html("<p>a <strong>b")
  end

  def test_a_closing_tag_closes_the_tags_opened_inside_it
    assert_equal "<ul><li><em>one</em></li></ul><p>x</p>", Yan.summary_html("<ul><li><em>one</ul><p>x</p>")
  end

  def test_a_closing_tag_with_nothing_to_close_is_escaped
    assert_equal "a&lt;/p&gt;<ul>b</ul>&lt;/ul&gt;&lt;/br&gt;", Yan.summary_html("a</p><ul>b</ul></ul></br>")
  end

  # The pipeline writes tags in lower case, with nothing inside the brackets.
  def test_uppercase_or_spaced_tags_are_escaped
    assert_equal "&lt;P&gt;a&lt;/P&gt;", Yan.summary_html("<P>a</P>")
    assert_equal "&lt;p\n&gt;a&lt;/p &gt;", Yan.summary_html("<p\n>a</p >")
    assert_equal "&lt;\np&gt;", Yan.summary_html("<\np>")
  end

  def test_no_text_unless_a_string
    [nil, 1, ["<p>a</p>"], { "html" => "<p>a</p>" }].each { |html| assert_nil Yan.summary_html(html), html.inspect }
  end

  def test_no_text_unless_valid_utf8
    assert_nil Yan.summary_html("<p>a\xFF</p>")
  end
end

# Builds vote pages: one with every position, one Speaker election.
class VotePageTest < Minitest::Test
  include SiteBuild

  def member(id, state, district)
    { "bioguide_id" => id, "official_full_name" => "Member #{id}", "first_name" => "Member", "last_name" => id,
      "party" => "R", "caucus_party" => "R", "chamber" => "house", "state" => state, "district" => district,
      "is_current" => true, "is_voting_member" => true }
  end

  def vote(roll, question)
    { "vote_id" => "h119-1-000#{roll}", "congress" => 119, "chamber" => "house", "session" => 1,
      "roll_number" => roll, "vote_date" => "2025-01-03", "question" => question, "result" => "Passed" }
  end

  def doc(positions, totals)
    { "positions" => positions, "party_totals" => { "R" => totals }, "caucus_majority_position" => {},
      "against_party_majority" => [], "summary" => nil }
  end

  def pages
    @pages ||= build_site(
      [member("A000001", "AL", 1), member("A000002", "AL", 2), member("A000003", "AL", 3), member("A000004", "AL", 4), member("A000005", "ZZ", 1)],
      [[vote(1, "On Passage"), doc({ "A000001" => "Yea", "A000002" => "Present", "A000003" => "Not Voting",
                                     "A000004" => "Nay", "A000005" => "Yea" },
                                   { "yes" => 2, "no" => 1, "present" => 1, "not_voting" => 1 })],
       [vote(2, "Election of the Speaker").merge("result" => "Johnson", "result_bioguide_id" => "A000001"),
        doc({ "A000001" => "Johnson", "A000002" => "Johnson", "A000003" => "Not Voting" },
                                                { "other" => 2, "not_voting" => 1 })]]
    )
  end

  def test_every_position_is_on_the_party_grid_and_the_state_map
    html = pages.fetch("/votes/119/house/1/1/index.html")
    %w[yea present nv].each { |mark| assert_equal 1, html.scan(%(<g class="dot #{mark}")).size, mark }
    assert_includes html, '<g class="dot nay" fill="url(#hatch-R)">'
    assert_includes html, 'data-vmap data-src="/assets/maps/119.json" data-chamber="house"'
    # vote-map.js calls the zoom map-zoom.js defines, so it has to load second.
    assert_operator html.index("/assets/js/map-zoom.js"), :<, html.index("/assets/js/vote-map.js")
    assert_includes html, '<h2 id="state-h" class="section-h sm">By district</h2>'
    assert_includes assert_vote_toc_resolves(html), "state-h"
    seats = JSON.parse(html[%r{<script type="application/json" data-seats>(.*?)</script>}m, 1])
    assert_equal({ "AL-1" => ["yea"], "AL-2" => ["present"], "AL-3" => ["nv"], "AL-4" => ["nay"] },
                 seats.transform_values { |s| s["marks"] })
    assert_includes html, %(<th scope="row">Alabama</th><td class="r">1</td><td class="r">1</td><td class="r">1</td><td class="r">1</td>)
    # A000005's state code isn't on the map.
    assert_includes html, "Not on the map: 1 member with no seat drawn on it, such as a delegate from the District of Columbia " \
                          "or a territory. See the table by state."
  end

  # A member who has since changed party, caucus and district shows as they
  # were, on the vote page and the member page.
  def test_a_vote_shows_members_party_and_seat_as_of_the_vote
    now = member("A000001", "AL", 7).merge("party" => "I", "caucus_party" => "D")
    then_seat = { "chamber" => "house", "state" => "AL", "district" => 1, "party" => "R", "caucus_party" => "R" }
    d = doc({ "A000001" => "Nay" }, { "no" => 1 }).merge(
      "members_as_of_vote" => { "A000001" => then_seat }, "caucus_majority_position" => { "R" => "yes", "D" => "no" },
      "against_party_majority" => [{ "bioguide_id" => "A000001", "position" => "Nay" }]
    )
    built = build_site([now], [[vote(1, "On Passage"), d]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes html, "R-AL-1"
    refute_includes html, "AL-7"
    seats = JSON.parse(html[%r{<script type="application/json" data-seats>(.*?)</script>}m, 1])
    assert_equal({ "AL-1" => "Alabama, 1st District: Member A000001 (R), Nay" }, seats.transform_values { |s| s["title"] })
    assert_includes html, "R majority voted Yea"
    assert_includes built.fetch("/members/A000001/index.html"), "R majority voted Yea"
  end

  def test_a_speaker_election_names_the_top_candidate_by_party_and_seat_as_of_the_vote
    now = member("A000001", "AL", 7).merge("party" => "I", "caucus_party" => "D")
    then_seat = { "chamber" => "house", "state" => "AL", "district" => 1, "party" => "R", "caucus_party" => "R" }
    v = vote(1, "Election of the Speaker").merge("result" => "Alpha", "result_bioguide_id" => "A000001")
    d = doc({ "A000001" => "Alpha" }, { "other" => 1 }).merge("members_as_of_vote" => { "A000001" => then_seat })
    html = build_site([now], [[v, d]]).fetch("/votes/119/house/1/1/index.html")
    assert_includes html, "Most votes: Member A000001 (R-AL-1)"
    refute_includes html, "AL-7"
  end

  # Another Congress's vote gets that Congress's map only when its file gives seats as of the vote.
  def test_another_congress_gets_its_own_map_with_seats_as_of_the_vote
    other = vote(1, "On Passage").merge("vote_id" => "h120-1-0001", "congress" => 120)
    d = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    page = ->(doc) { build_site([member("A000001", "AL", 1)], [[other, doc]]).fetch("/votes/120/house/1/1/index.html") }
    assert_includes page.call(d.merge("members_as_of_vote" => {})), 'data-src="/assets/maps/120.json"'
    refute_includes page.call(d), "data-vmap"
  end

  # A vote with no measure or vote title (a Speaker election) has the question
  # as its search result title once, not "question: question".
  def test_a_speaker_election_search_title_names_the_question_once
    assert_includes pages.fetch("/votes/119/house/1/2/index.html"),
                    'data-title="Election of the Speaker (House, Jan. 3, 2025)"'
  end

  # The Speaker election's vote page links the leadership explainer.
  def test_a_speaker_election_vote_page_links_the_leaders_explainer
    assert_includes pages.fetch("/votes/119/house/1/2/index.html"),
                    '<a class="link small" href="/how/leaders/" data-pagefind-ignore>How congressional leaders are chosen</a>'
  end

  # A definition with an explainer page links it from the vote page and About;
  # one without links only How votes work.
  def test_an_expulsion_vote_links_the_explainer
    expel = vote(1, "On Agreeing to the Resolution").merge("measure_title" => "Expelling Member A000001")
    built = build_site([member("A000001", "AL", 1)],
                       [[expel, doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    link = '<a class="link small" href="/how/expulsion/" data-pagefind-ignore>How expulsion works</a>'
    assert_includes built.fetch("/votes/119/house/1/1/index.html"), link
    refute_includes without_footer(built.fetch("/votes/119/house/1/2/index.html")), "/how/expulsion/"
    assert_includes built.fetch("/about/index.html"), '<a href="/how/expulsion/">How expulsion works</a>.'
    assert_includes built.fetch("/how/expulsion/index.html"), "<h1 class=\"vote-h\">How expulsion works</h1>"
  end

  # A vote on a measure links How a bill becomes law; a vote with no measure doesn't.
  def test_a_vote_on_a_measure_links_how_a_bill_becomes_law
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("bill_type" => "hr"), doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    link = '<a class="link small" href="/how/bills/" data-pagefind-ignore>How a bill becomes law</a>'
    assert_includes built.fetch("/votes/119/house/1/1/index.html"), link
    refute_includes without_footer(built.fetch("/votes/119/house/1/2/index.html")), "/how/bills/"
    assert_includes without_footer(built.fetch("/about/index.html")), '<a href="/how/bills/">How a bill becomes law</a>'
    assert_includes built.fetch("/how/bills/index.html"), "<h1 class=\"vote-h\">How a bill becomes law</h1>"
  end

  # A vote page links its kind of vote's own dictionary page; the dictionary
  # page has every entry as an anchor, each linking its term page; About and
  # the 404 page link the dictionary.
  def test_a_vote_links_its_dictionary_entry
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Motion to Table"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    assert_includes built.fetch("/votes/119/house/1/1/index.html"),
                    '<a class="link small" href="/how/dictionary/table/" data-pagefind-ignore>Motion to table in the dictionary</a>'
    assert_includes built.fetch("/how/dictionary/table/index.html"), '<h1 class="vote-h">Motion to table</h1>'
    page = built.fetch("/how/dictionary/index.html")
    ids = page.scan(/<dt id="([^"]*)">/).flatten
    assert_equal Yan.dictionary(ProcedureTest::PROCEDURES).map { |e| e["key"] }, ids
    assert_includes page, '<dt id="filibuster"><a href="/how/dictionary/filibuster/">Filibuster (Senate)</a></dt>'
    assert_includes page, 'See also: <a href="#cloture">Cloture (Senate)</a>.</dd>'
    assert_includes page, '<a href="/how/expulsion/">How expulsion works</a>.'
    page[%r{<dl>.*</dl>}m].scan(/href="#([^"]*)"/).flatten.each { |id| assert_includes ids, id }
    assert_includes built.fetch("/about/index.html"), '<a href="/how/dictionary/">dictionary of floor terms</a>'
    assert_includes without_footer(built.fetch("/404.html")), 'href="/how/dictionary/"'
    # The 404 page lists the explainers, not the /how/ hub itself.
    refute_includes built.fetch("/404.html")[%r{<h2>How things work</h2>.*?</ul>}m], 'href="/how/"'
  end

  def path_doc
    doc({ "A000001" => "Yea" }, { "yes" => 1 }).merge("path" => { "track" => "law", "steps" => [
      { "key" => "introduced", "label" => "Introduced", "status" => "done", "date" => "2025-01-03",
        "anchor" => "introduced", "current" => false },
      { "key" => "passed_house", "label" => "Passed House", "status" => "done", "date" => "2025-02-01",
        "anchor" => "first-chamber", "current" => true },
      { "key" => "differences", "label" => "Differences resolved", "status" => "skipped", "date" => nil,
        "anchor" => "differences", "current" => false },
      { "key" => "became_law", "label" => "Became law", "status" => "upcoming", "date" => nil,
        "anchor" => "president", "current" => false },
    ] })
  end

  # The path lists each step with its date or status, marks the step this vote was
  # taken at, and links each step to its part of How a bill becomes law.
  def test_a_vote_on_a_measure_shows_its_path
    v = vote(1, "On Passage").merge("bill_type" => "hr", "measure_number" => "H R 1", "measure_label" => "H.R. 1")
    built = build_site([member("A000001", "AL", 1)],
                       [[v, path_doc], [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes html, '<h2 id="path-h" class="section-h sm">Path of H.R. 1</h2>'
    assert_includes html, '<li class="step done current" aria-current="step">'
    assert_match %r{<span class="kicker">This vote was taken here</span>\s+<a class="link" href="/how/bills/#first-chamber">Passed House</a>}, html
    assert_includes html, "Feb. 1, 2025"
    assert_includes html, "Not needed"
    assert_includes html, '<span class="visually-hidden">Not reached</span>'
    refute_includes built.fetch("/votes/119/house/1/2/index.html"), 'id="path-h"'
  end

  # Below the tally: the measure's part, then how members voted, then sources,
  # each linked from "On this page"; a vote on no measure has no measure part.
  def test_a_vote_page_groups_its_sections_and_lists_them
    v = vote(1, "On Passage").merge("bill_type" => "hr", "measure_number" => "H R 1", "measure_label" => "H.R. 1",
                                    "source_url" => "https://clerk.house.gov/evs/2025/roll001.xml")
    built = build_site([member("A000001", "AL", 1)],
                       [[v, path_doc], [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    order = ['id="part-measure-h"', 'id="path-h"', 'id="summary-h"', 'id="part-members-h"', 'id="roll-h"', 'id="sources-h"']
    positions = order.map { |s| html.index(s) }
    refute_includes positions, nil
    assert_equal positions.sort, positions
    assert_equal %w[state-h path-h summary-h roll-h sources-h], assert_vote_toc_resolves(html)
    toc = html[%r{<nav class="toc small vote-toc" aria-label="On this page"[^>]*>(.*?)</nav>}m, 1]
    refute_includes toc, "#measure-votes-h"
    assert_includes toc, %(<li class="toc-part">H.R. 1)

    other = built.fetch("/votes/119/house/1/2/index.html")
    refute_includes other, "part-measure-h"
    assert_equal %w[state-h roll-h], assert_vote_toc_resolves(other)
    assert_includes other, 'id="part-members-h"'
  end

  # A House vote on a renamed bill shows the floor schedule's name under the heading.
  def test_a_vote_page_shows_the_floor_schedule_name
    listed = { "measure" => "Senate amendment to H.R. 1", "title" => "New Name Act", "week_date" => "2025-01-03" }
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Motion to Concur in the Senate Amendment"),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 }).merge("floor_schedule_name" => listed)],
                        [vote(2, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    assert_includes built.fetch("/votes/119/house/1/1/index.html"),
                    '<p class="soft">Listed on the House floor schedule as Senate amendment to H.R. 1: New Name Act.</p>'
    refute_includes built.fetch("/votes/119/house/1/2/index.html"), "Listed on the House floor schedule"
  end

  def measure_vote(id, chamber, date, roll, extra = {})
    { "vote_id" => id, "congress" => 119, "chamber" => chamber, "session" => 1, "roll_number" => roll,
      "vote_date" => date, "question" => "Q#{roll}", "result" => "Passed", "url" => "/#{id}/" }.merge(extra)
  end

  def party_view(parties)
    { "by_party" => parties.map { |p, yes, no| { "party" => p, "yes" => yes, "no" => no } } }
  end

  # Votes group by bill (Congress, type, number) or by nomination (PN
  # number), across chambers; a measure with one roll call, and votes on no
  # measure, get no table. Rows run by date, then chamber and roll number.
  def test_measure_votes_group_by_measure_in_date_and_roll_order
    hr1 = { "bill_type" => "hr", "bill_number" => "1" }
    votes = [
      measure_vote("s119-1-0009", "senate", "2025-03-01", 9, hr1),
      measure_vote("h119-1-0005", "house", "2025-02-01", 5, hr1.merge("amendment_number" => "18")),
      measure_vote("h119-1-0003", "house", "2025-02-01", 3, hr1),
      measure_vote("h120-1-0001", "house", "2027-02-01", 1, hr1.merge("congress" => 120)),
      measure_vote("h119-1-0006", "house", "2025-02-02", 6, { "bill_type" => "hres", "bill_number" => "1" }),
      measure_vote("s119-1-0002", "senate", "2025-01-10", 2, { "measure_number" => "PN11-22", "amendment_number" => "S.Amdt. 9" }),
      measure_vote("s119-1-0001", "senate", "2025-01-09", 1, { "measure_number" => "PN11-22" }),
      measure_vote("h119-1-0007", "house", "2025-02-03", 7, { "measure_number" => "QUORUM" }),
      measure_vote("h119-1-0008", "house", "2025-02-03", 8, { "measure_number" => "QUORUM" }),
    ]
    views = {
      "s119-1-0009" => party_view([["D", 40, 5], ["I", 0, 2], ["R", 50, 0]]),
      "h119-1-0005" => party_view([["D", 200, 10], ["I", 0, 0], ["R", 3, 210]]),
      "h119-1-0003" => party_view([["D", 1, 2], ["R", 3, 4]]),
    }
    groups = Yan.measure_votes(votes, views)
    assert_equal %w[h119-1-0003 h119-1-0005 s119-1-0009 s119-1-0001 s119-1-0002].sort, groups.keys.sort
    bill = groups["s119-1-0009"]
    assert_same bill, groups["h119-1-0003"]
    assert_equal %w[h119-1-0003 h119-1-0005 s119-1-0009], bill["rows"].map { |r| r["vote_id"] }
    assert_equal [2, 1], [bill["house"], bill["senate"]]
    assert_equal({ "vote_id" => "h119-1-0005", "url" => "/h119-1-0005/", "date" => "2025-02-01", "chamber" => "House",
                   "question" => "Q5", "amendment" => "Amendment 18", "result" => "Passed", "tie" => nil,
                   "split" => "D 200–10 · R 3–210" }, bill["rows"][1])
    # I shows when an independent voted Yea or Nay.
    assert_equal "D 40–5 · I 0–2 · R 50–0", bill["rows"][2]["split"]
    nomination = groups["s119-1-0001"]
    assert_equal %w[s119-1-0001 s119-1-0002], nomination["rows"].map { |r| r["vote_id"] }
    assert_equal ["S.Amdt. 9", ""], nomination["rows"].reverse.map { |r| r["amendment"].to_s }
  end

  # Each vote page on a measure with several roll calls lists them all, its own
  # marked and the others linked; a measure with more than 10 collapses them.
  def test_a_vote_page_lists_the_roll_calls_on_its_measure
    on_hr = ->(roll, extra = {}) {
      vote(roll, "On Question #{roll}").merge("vote_id" => "h119-1-#{format("%04d", roll)}", "bill_type" => "hr",
                                               "bill_number" => "1", "measure_label" => "H.R. 1").merge(extra)
    }
    yea = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    tied = { "tie_breaker_by" => "Vice President", "tie_breaker_vote" => "Yea" }
    built = build_site([member("A000001", "AL", 1)],
                       [[on_hr[1], yea], [on_hr[2, { "amendment_number" => "7" }.merge(tied)], yea], [vote(3, "On Passage"), yea]])
    html = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes html, '<h2 id="measure-votes-h" class="section-h sm">Roll calls on H.R. 1</h2>'
    assert_includes assert_vote_toc_resolves(html), "measure-votes-h"
    assert_includes html, "2 roll calls, procedural votes included: 2 in the House."
    assert_match %r{<tr class="current" aria-current="page">\s*<td class="nums date">Jan\. 3, 2025 <span class="small soft">House</span></td>\s*<td class="question"><span class="kicker">This vote</span> On Question 1</td>}, html
    assert_includes html, '<a class="headline-link" href="/votes/119/house/1/2/">On Question 2</a> <span class="soft">(Amendment 7)</span>'
    assert_includes html, '<td class="nums split">R 1–0</td>'
    # The party split leaves out a tie-breaking vote, so the row names it.
    assert_includes html, '<td>Passed <span class="small soft tie">The Vice President voted Yea to break the tie.</span></td>'
    assert_equal 1, html.scan("to break the tie.</span>").size
    refute_includes html, "Show all 2"
    refute_includes built.fetch("/votes/119/house/1/3/index.html"), "measure-votes-h"

    # Ten rows show as they are; eleven collapse.
    ten = build_site([member("A000001", "AL", 1)], (1..10).map { |r| [on_hr[r], yea] })
    refute_includes ten.fetch("/votes/119/house/1/10/index.html"), "Show all"
    many = build_site([member("A000001", "AL", 1)], (1..11).map { |r| [on_hr[r], yea] })
    assert_includes many.fetch("/votes/119/house/1/11/index.html"), '<summary class="small">Show all 11</summary>'
  end

  # With 12 roll calls on a measure, a vote page shows its own row and two on
  # each side (fewer at either end), and "Show all" holds all 12 rows, so the
  # window's rows are rendered twice: once in the window, once in the full list.
  def test_a_vote_page_on_a_measure_with_many_roll_calls_shows_a_window_and_all_rows
    on_hr = ->(roll) {
      vote(roll, "On Question #{roll}").merge("vote_id" => "h119-1-#{format("%04d", roll)}", "bill_type" => "hr",
                                               "bill_number" => "1", "measure_label" => "H.R. 1")
    }
    yea = doc({ "A000001" => "Yea" }, { "yes" => 1 })
    built = build_site([member("A000001", "AL", 1)], (1..12).map { |r| [on_hr[r], yea] })
    # Roll calls shown in the window (before the "Show all" list) and in the full list.
    rolls = lambda do |html|
      window, full = html[%r{<section class="section" aria-labelledby="measure-votes-h".*?</section>}m].split('<details class="crs">')
      [window, full].map { |part| part.scan(/On Question (\d+)/).flatten.map(&:to_i).uniq }
    end
    { 1 => [1, 2, 3], 6 => [4, 5, 6, 7, 8], 12 => [10, 11, 12] }.each do |roll, expected|
      html = built.fetch("/votes/119/house/1/#{roll}/index.html")
      window, full = rolls.call(html)
      assert_equal expected, window, "window on roll #{roll}"
      assert_equal (1..12).to_a, full, "full list on roll #{roll}"
      assert_includes html, '<summary class="small">Show all 12</summary>'
      section = html[%r{<section class="section" aria-labelledby="measure-votes-h".*?</section>}m]
      assert_equal 1, section.scan('aria-current="page"').size, "only the window marks the current row"
      assert_equal 2, section.scan(%r{<span class="kicker">This vote</span>}).size, "the current row shows in both lists"
    end
  end

  def test_the_path_view_keeps_only_known_statuses_anchors_and_dates
    path = { "steps" => [
      { "label" => "A", "status" => "done", "date" => "2025-13-99x", "anchor" => "elsewhere", "current" => "yes" },
      { "label" => "B", "status" => "unknown" },
      { "label" => 5, "status" => "done" },
    ] }
    assert_equal [{ "label" => "A", "status" => "done", "current" => false, "date" => nil, "anchor" => nil,
                    "method" => nil }],
                 Yan.bill_path_view(path)
    assert_nil Yan.bill_path_view({ "steps" => [{ "label" => "B", "status" => "unknown" }] })
    assert_nil Yan.bill_path_view(nil)
    assert_nil Yan.bill_path_view({ "steps" => [] })
  end

  # Every senator has a state, so on a Senate vote only one with no state on
  # record is off the map, and the table by state can't list them either.
  def test_a_senate_vote_names_senators_with_no_state_on_record
    senator = ->(id, state) { member(id, state, nil).merge("chamber" => "senate") }
    senate_vote = ->(roll) { vote(roll, "On Passage").merge("vote_id" => "s119-1-000#{roll}", "chamber" => "senate") }
    built = build_site([senator["S000001", "AL"], senator["S000002", "ZZ"], senator["S000003", "ZZ"]],
                       [[senate_vote[1], doc({ "S000001" => "Yea", "S000002" => "Nay" }, { "yes" => 1, "no" => 1 })],
                        [senate_vote[2], doc({ "S000001" => "Yea", "S000002" => "Nay", "S000003" => "Nay" },
                                             { "yes" => 1, "no" => 2 })]])
    one = built.fetch("/votes/119/senate/1/1/index.html")
    assert_includes one, 'data-chamber="senate"'
    assert_includes one, '<h2 id="state-h" class="section-h sm">By state</h2>'
    assert_includes one, "Not on the map: 1 senator with no state on record. District and state lines"
    refute_includes one, "such as a delegate"
    assert_includes built.fetch("/votes/119/senate/1/2/index.html"), "Not on the map: 2 senators with no state on record."
  end

  # The built site's meta is the 119th Congress. A 120th vote has shapes but its
  # members' districts aren't known; a 99th vote has no shapes at all.
  def test_map_only_for_votes_in_the_member_datas_congress_with_shapes
    built = build_site([member("A000001", "AL", 1)],
                       [99, 120].map { |c| [vote(1, "On Passage").merge("congress" => c), doc({ "A000001" => "Yea" }, { "yes" => 1 })] })
    %w[99 120].each do |c|
      html = built.fetch("/votes/#{c}/house/1/1/index.html")
      # With no map to draw districts, the House heading names the table.
      assert_includes html, '<h2 id="state-h" class="section-h sm">By state</h2>', c
      refute_includes html, "data-vmap", c
    end
  end

  # A Congress with no map files yet (no site/_maps or assets/maps file for it):
  # the site still builds, /find/ says so and keeps the name search, and its
  # votes show the by-state table without a map.
  def test_a_congress_with_no_map_still_builds
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("vote_id" => "h121-1-0001", "congress" => 121),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 })]],
                       congress: 121)
    find = built.fetch("/find/index.html")
    assert_includes find, "The district map for this Congress isn't available yet."
    assert_includes find, 'action="/members/"'
    %w[data-dmap data-zip map-zoom.js district-map.js].each { |s| refute_includes find, s }
    html = built.fetch("/votes/121/house/1/1/index.html")
    assert_includes html, '<h2 id="state-h" class="section-h sm">By state</h2>'
    %w[data-vmap map-zoom.js vote-map.js].each { |s| refute_includes html, s }
  end

  # The House's records don't give the share, so for both chambers it comes from required_share.
  def test_the_tally_note_gives_the_yeas_needed_and_the_share
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Motion to Suspend the Rules and Pass").merge("required_share" => "2/3", "yeas_needed" => 1,
                                                                             "yea_count" => 1, "nay_count" => 0),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage").merge("required_share" => "3/5"), doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(3, "On Passage"), doc({ "A000001" => "Yea" }, { "yes" => 1 })]])
    assert_includes built.fetch("/votes/119/house/1/1/index.html"), "1 members recorded. 1 needed to carry, two-thirds of those voting."
    assert_includes built.fetch("/votes/119/house/1/2/index.html"), "1 members recorded. Needed to carry: three-fifths of senators."
    three = built.fetch("/votes/119/house/1/3/index.html")
    assert_includes three, "1 members recorded."
    refute_includes three, "needed"
  end

  # The flag comes from the votes model (no_votes_against); the vote page adds it to the
  # result line and /votes/ marks each row for its "No votes against" tab.
  def test_a_vote_with_no_votes_against_says_so_and_can_be_filtered
    built = build_site([member("A000001", "AL", 1)],
                       [[vote(1, "On Passage").merge("yea_count" => 1, "nay_count" => 0, "no_votes_against" => true),
                         doc({ "A000001" => "Yea" }, { "yes" => 1 })],
                        [vote(2, "On Passage").merge("yea_count" => 0, "nay_count" => 1, "no_votes_against" => false),
                         doc({ "A000001" => "Nay" }, { "no" => 1 })]])
    assert_match %r{<span class="kicker result">[^<]+ · No votes against</span>}, built.fetch("/votes/119/house/1/1/index.html")
    refute_includes built.fetch("/votes/119/house/1/2/index.html"), "No votes against"
    list = built.fetch("/votes/index.html")
    assert_equal 1, list.scan('data-against="none"').size
    assert_equal 1, list.scan('data-against="some"').size
    assert_includes list, '<button type="button" data-tab="against" data-value="none" aria-pressed="false">No votes against</button>'
  end

  def test_no_grids_for_a_speaker_election
    html = pages.fetch("/votes/119/house/1/2/index.html")
    refute_includes html, "grid-chart"
    refute_includes html, "By state"
    assert_includes html, '<span class="kicker result">Most votes: Member A000001 (R-AL-1)</span>'
  end
end

class ScheduleTest < Minitest::Test
  def test_category_drops_the_house_lead_in
    assert_equal "Under suspension of the rules",
                 Yan.schedule_category("Items that may be considered under suspension of the rules")
    assert_equal "Pursuant to a rule", Yan.schedule_category("Items that may be considered pursuant to a rule")
    assert_nil Yan.schedule_category("Items that may be considered")
    assert_nil Yan.schedule_category(nil)
  end

  def test_convene_label
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET", Yan.convene_label("2026-11-16T15:00:00")
    assert_equal "Thursday, Nov. 12, 2026, at noon ET", Yan.convene_label("2026-11-12T12:00:00")
    assert_equal "Tuesday, Nov. 17, 2026, at 10:30 a.m. ET", Yan.convene_label("2026-11-17T10:30:00")
  end

  def item(chamber, id, week: nil, vote_id: nil)
    { "chamber" => chamber, "item_id" => id, "week_date" => week, "vote_id" => vote_id,
      "category" => "Items that may be considered under suspension of the rules" }
  end

  def test_coming_up_skips_voted_items_and_earlier_house_weeks
    votes = { "h1" => { "url" => "/votes/119/house/2/1/", "result_label" => "Passed" } }
    view = Yan.schedule_view({ "items" => [
      item("house", "a", week: "2026-11-09"),
      item("house", "b", week: "2026-11-16", vote_id: "h1"),
      item("house", "c", week: "2026-11-16"),
      item("senate", "d"),
      item("senate", "e", vote_id: "s9")
    ], "senate_next_convene_et" => "2026-11-16T15:00:00" }, votes, Date.new(2026, 11, 13))

    assert_equal ["c"], view["upcoming_house"].map { |i| i["item_id"] }
    assert_equal "2026-11-16", view["upcoming_week"]
    assert_equal ["d"], view["upcoming_senate"].map { |i| i["item_id"] }
    assert_equal ["2026-11-09", "2026-11-16"], view["house_weeks"].map { |w| w["week_date"] }
    voted = view["house_weeks"].last["groups"].first["items"].first
    assert_equal ["/votes/119/house/2/1/", "Passed"], [voted["vote_url"], voted["result_label"]]
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET", view["senate_next_convene"]
  end

  def test_senate_items_without_a_house_schedule
    view = Yan.schedule_view({ "items" => [item("senate", "d")] }, {}, Date.new(2026, 11, 13))
    assert_equal [["d"], [], nil, []],
                 [view["upcoming_senate"].map { |i| i["item_id"] }, view["upcoming_house"], view["upcoming_week"],
                  view["house_weeks"]]
  end

  def test_empty_schedule
    view = Yan.schedule_view({ "items" => [] }, {}, Date.new(2026, 11, 13))
    assert_equal [[], [], nil, nil], view.values_at("upcoming_house", "upcoming_senate", "upcoming_week",
                                                   "senate_next_convene")
  end

  def test_a_convene_time_already_past_is_left_out_of_the_text
    schedule = { "items" => [], "senate_next_convene_et" => "2026-11-16T15:00:00" }
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET",
                 Yan.schedule_view(schedule, {}, Time.new(2026, 11, 16, 14, 59))["senate_next_convene"]
    assert_nil Yan.schedule_view(schedule, {}, Time.new(2026, 11, 16, 15, 1))["senate_next_convene"]
  end
end

# One House item in a floor schedule export.
module HouseItem
  def house(id, label, title, bill_type: nil, url: nil, vote_id: nil)
    { "chamber" => "house", "item_id" => id, "week_date" => "2026-11-09",
      "category" => "Items that may be considered under suspension of the rules", "question" => nil,
      "measure_number" => label, "bill_type" => bill_type, "measure_label" => label, "title" => title,
      "amends" => nil, "congress_gov_url" => url, "vote_id" => vote_id }
  end
end

# Builds /schedule/ on Friday, Nov. 13, 2026, from a small floor schedule export.
class SchedulePageTest < Minitest::Test
  include SiteBuild
  include HouseItem

  MEMBER = {
    "bioguide_id" => "Z000001", "official_full_name" => "Jane Doe", "first_name" => "Jane", "last_name" => "Doe",
    "party" => "R", "caucus_party" => "R", "chamber" => "house", "state" => "AL", "district" => 4,
    "is_current" => true, "is_voting_member" => true
  }.freeze

  VOTE = {
    "vote_id" => "h119-2-0316", "congress" => 119, "chamber" => "house", "session" => 2, "roll_number" => 316,
    "vote_date" => "2026-11-10", "question" => "On Passage", "result" => "Passed", "bill_type" => "hr",
    "bill_number" => "5549", "measure_number" => "H R 5549", "measure_title" => "Voted Act"
  }.freeze

  DOC = { "positions" => { "Z000001" => "Yea" }, "party_totals" => { "R" => { "yes" => 1 } },
          "caucus_majority_position" => {}, "against_party_majority" => [], "summary" => nil }.freeze

  def senate(id, label, title, amends: nil)
    { "chamber" => "senate", "item_id" => id, "filed_date" => "2026-11-12", "question" => "On the Cloture Motion",
      "measure_number" => nil, "bill_type" => nil, "measure_label" => label, "title" => title,
      "amends" => amends, "congress_gov_url" => nil, "vote_id" => nil }
  end

  def page
    @page ||= build_site([MEMBER], [[VOTE, DOC]], files: "schedule/index.html", time: "2026-11-13 12:00:00 -0500",
                         schedule: { "items" => [
                           house("a", "H.R. 3978", "Linked Act", bill_type: "hr",
                                 url: "https://www.congress.gov/bill/119th-congress/house-bill/3978"),
                           house("b", "H.R. 5549", "Voted Act", bill_type: "hr", vote_id: "h119-2-0316"),
                           house("c", "H. Res. ___", "Unnumbered resolution"),
                           house("f", nil, "House item with no label"),
                           senate("d", "PN1272-3", "A nomination"),
                           senate("e", "Amendment to H.R. 2347", "An amendment", amends: "H.R. 2347"),
                           senate("g", nil, "Senate item with no label")
                         ], "senate_next_convene_et" => "2026-11-16T15:00:00" })["/schedule/index.html"]
  end

  def week(date) = page[/<section class="cal-week" data-row data-week="#{date}".*?<\/section>/m]

  def test_the_convene_time_shows_until_it_has_passed
    assert_includes page, "The Senate is scheduled to convene Monday, Nov. 16, 2026, at 3 p.m. ET."
    assert_includes week("2026-11-16"), "3 p.m. ET"
    after = build_site([MEMBER], [[VOTE, DOC]], files: "schedule/index.html", time: "2026-11-16 15:30:00 -0500",
                       schedule: { "items" => [], "senate_next_convene_et" => "2026-11-16T15:00:00" })
    refute_includes after["/schedule/index.html"], "scheduled to convene"
    refute_includes after["/schedule/index.html"], "3 p.m. ET"
  end

  def test_house_items_are_pending_in_their_week_and_the_voted_one_is_on_its_day
    this_week = week("2026-11-09")
    pending = this_week[/House: on this week.*/m]
    assert_includes pending, %(href="https://www.congress.gov/bill/119th-congress/house-bill/3978")
    assert_includes pending, "Items that may be considered under suspension of the rules"
    refute_includes pending, "Voted Act"
    # The roll call is in Tuesday's cell, the day it was taken.
    tuesday = this_week[/<span class="kicker soft">Tue<\/span>.*?<span class="kicker soft">Wed<\/span>/m]
    assert_includes tuesday, %(<a class="headline-link" href="/votes/119/house/2/316/">)
  end

  def test_house_items_decided_without_a_roll_call_show_the_clerks_wording
    items = [house("a", "H.R. 1", "Pending Act"),
             house("b", "H.R. 2", "Decided Act").merge(
               "decided_date" => "2026-11-10", "decided_question" => "On motion to suspend the rules & pass the bill",
               "decided_outcome" => "Agreed to by voice vote"
             )]
    html = build_site([MEMBER], [[VOTE, DOC]], files: "schedule/index.html", time: "2026-11-13 12:00:00 -0500",
                      schedule: { "items" => items })["/schedule/index.html"]
    pending, decided = html.split("decided without a roll call</h4>", 2)
    assert_includes pending, "no decision recorded yet</h4>"
    refute_includes pending, "Decided Act"
    assert_includes li(decided, "Decided Act"),
                    "On motion to suspend the rules &amp; pass the bill: Agreed to by voice vote, Nov. 10, 2026"
  end

  # The home page passes each item's place to start rows past its third
  # hidden; this page doesn't, so every item shows.
  def test_no_item_starts_hidden
    assert_operator page.scan('<li class="vote-item"').size, :>, 3
    refute_match(/<li class="vote-item"[^>]* hidden>/, page)
  end

  def test_an_item_with_no_bill_type_or_link_is_unlinked
    item = li(week("2026-11-09"), "Unnumbered resolution")
    assert_includes item, %(<div class="unlinked">)
    assert_includes item, "H. Res. ___"
    refute_includes item, "<a "
  end

  def li(html, title) = html[/<li class="vote-item"[^>]*>(?:(?!<\/li>).)*#{Regexp.escape(title)}.*?<\/li>/m]

  def test_an_item_with_no_label_shows_no_empty_kicker_or_separator
    house = li(week("2026-11-09"), "House item with no label")
    refute_includes house, "kicker"
    senate = li(week("2026-11-16"), "Senate item with no label")
    assert_includes senate, %(<span class="small soft">On the Cloture Motion</span>)
  end

  def test_cloture_motions_sit_in_the_week_the_senate_next_convenes
    refute_includes week("2026-11-09"), "Senate: cloture motions filed"
    next_week = week("2026-11-16")
    assert_includes next_week, "Cloture filed Nov. 12, 2026"
    assert_includes next_week, "On the Cloture Motion · PN1272-3"
    assert_includes next_week, "On the Cloture Motion · Amendment to H.R. 2347"
    assert_includes page, "The Senate is scheduled to convene Monday, Nov. 16, 2026, at 3 p.m. ET."
  end

  def test_the_senate_note_gives_cloture_timing_from_procedures_yml
    cloture = ProcedureTest::PROCEDURES["questions"].find { |q| q["key"] == "cloture" }
    refute_empty cloture["timing"].to_s
    assert_includes page, "#{cloture["definition"]} #{cloture["timing"]} Source:"
  end

  # The streams moved to /watch/; old links to #live still land on a pointer there.
  def test_the_live_section_points_to_the_watch_page
    live = page[%r{<section id="live".*?</section>}m]
    assert_includes live, '<a class="link" href="/watch/">Watch live</a>'
    assert_includes page, '<a href="/watch/">Watch live</a>'
  end
end

class ScheduleCalendarTest < Minitest::Test
  FRIDAY = Date.new(2026, 11, 13)

  def vote(id, date, chamber, roll)
    { "vote_id" => id, "vote_date" => date, "chamber" => chamber, "roll_number" => roll,
      "url" => "/votes/#{id}/", "measure_label" => "H.R. #{roll}", "question" => "On Passage",
      "result_label" => "Passage: Passed" }
  end

  def item(chamber, id, week: nil, vote_id: nil)
    { "chamber" => chamber, "item_id" => id, "week_date" => week, "vote_id" => vote_id,
      "category" => "Items that may be considered under suspension of the rules" }
  end

  def calendar(items, votes, now = FRIDAY, convene = "2026-11-16T15:00:00")
    view = Yan.schedule_view({ "items" => items, "senate_next_convene_et" => convene }, {}, now)
    Yan.schedule_calendar(view, votes, now, convene)
  end

  def week(cal, date) = cal["weeks"].find { |w| w["week_date"] == date }

  def test_weeks_run_from_two_back_through_the_latest_scheduled_week
    cal = calendar([item("house", "a", week: "2026-11-16")], [])
    assert_equal %w[2026-10-26 2026-11-02 2026-11-09 2026-11-16], cal["weeks"].map { |w| w["week_date"] }
    assert_equal ["Oct. 26", "Nov. 2", "This week", "Next week"], cal["weeks"].map { |w| w["tab"] }
    assert_equal "2026-11-09", cal["default_week"]
  end

  def test_roll_calls_go_on_their_day_in_roll_order
    cal = calendar([], [vote("h2", "2026-11-10", "house", 316), vote("h1", "2026-11-10", "house", 315),
                        vote("s1", "2026-11-12", "senate", 262), vote("old", "2026-09-01", "house", 1)])
    days = week(cal, "2026-11-09")["days"]
    assert_equal %w[Mon Tue Wed Thu Fri], days.map { |d| d["weekday"] }
    assert_equal ["H.R. 315", "H.R. 316"], days[1]["house"].map { |v| v["label"] }
    assert_equal ["/votes/s1/"], days[3]["senate"].map { |v| v["url"] }
    assert_equal 3, week(cal, "2026-11-09")["roll_calls"]
    assert_equal %w[past past past past today], days.map { |d| d["when"] }
  end

  def test_weekend_days_only_when_something_is_on_them
    cal = calendar([], [vote("s1", "2026-11-07", "senate", 250)], FRIDAY, "2026-11-15T13:00:00")
    assert_equal %w[Mon Tue Wed Thu Fri Sat], week(cal, "2026-11-02")["days"].map { |d| d["weekday"] }
    sunday = week(cal, "2026-11-09")["days"].last
    assert_equal ["Sun", "1 p.m. ET"], sunday.values_at("weekday", "convene")
  end

  def test_pending_items_sit_under_their_week
    cal = calendar([item("house", "a", week: "2026-11-09"), item("house", "b", week: "2026-11-09", vote_id: "h1"),
                    item("house", "c", week: "2026-11-16"), item("senate", "d")], [])
    assert_equal ["a"], week(cal, "2026-11-09")["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    assert_equal ["c"], week(cal, "2026-11-16")["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    # Pending cloture motions go in the week the Senate next convenes.
    assert_equal [[], ["d"]], [week(cal, "2026-11-09")["senate_pending"],
                               week(cal, "2026-11-16")["senate_pending"].map { |i| i["item_id"] }]
  end

  def test_house_items_decided_without_a_roll_call_are_listed_apart
    decided = { "decided_date" => "2026-11-10", "decided_question" => "On passage",
                "decided_outcome" => "Passed by voice vote" }
    items = [item("house", "a", week: "2026-11-09"), item("house", "b", week: "2026-11-09").merge(decided)]
    this_week = week(calendar(items, []), "2026-11-09")
    assert_equal ["a"], this_week["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    assert_equal [["b", "On passage: Passed by voice vote, Nov. 10, 2026"]],
                 this_week["house_decided"].map { |i| i.values_at("item_id", "decided_label") }
    assert_equal ["a"], Yan.schedule_view({ "items" => items }, {}, FRIDAY)["upcoming_house"].map { |i| i["item_id"] }
    # Like pending items, they drop off once the week's Friday has passed.
    assert_equal [], week(calendar(items, [], Date.new(2026, 11, 14), nil), "2026-11-09")["house_decided"]
  end

  def test_a_pro_forma_senate_session_is_labeled
    schedule = { "items" => [], "senate_next_convene_et" => "2026-11-16T15:00:00",
                 "floor_status" => { "senate" => { "next_convene_pro_forma" => true } } }
    view = Yan.schedule_view(schedule, {}, FRIDAY)
    assert_equal "Monday, Nov. 16, 2026, at 3 p.m. ET (pro forma session)", view["senate_next_convene"]
    cal = Yan.schedule_calendar(view, [], FRIDAY, "2026-11-16T15:00:00")
    assert_equal ["3 p.m. ET (pro forma session)"], cal["weeks"].flat_map { |w| w["days"] }.filter_map { |d| d["convene"] }
  end

  def test_past_weeks_list_nothing_pending
    cal = calendar([item("house", "a", week: "2026-11-02")], [], FRIDAY, nil)
    assert_equal [], week(cal, "2026-11-02")["house_pending"]
    saturday = calendar([item("house", "a", week: "2026-11-09")], [], Date.new(2026, 11, 14), nil)
    assert_equal [], week(saturday, "2026-11-09")["house_pending"]
    assert_equal ["d"], calendar([item("senate", "d")], [], FRIDAY, nil)["weeks"].last["senate_pending"].map { |i| i["item_id"] }
  end

  def test_a_convene_time_already_past_is_dropped
    cal = calendar([], [], FRIDAY, "2026-11-12T10:00:00")
    assert_equal "2026-11-09", cal["weeks"].last["week_date"]
    assert(cal["weeks"].flat_map { |w| w["days"] }.none? { |d| d["convene"] })
  end

  def test_a_convene_time_earlier_today_is_dropped_once_passed
    convenes = ->(cal) { cal["weeks"].flat_map { |w| w["days"] }.filter_map { |d| d["convene"] } }
    assert_equal ["3 p.m. ET"], convenes.call(calendar([], [], Time.new(2026, 11, 16, 14, 59), "2026-11-16T15:00:00"))
    assert_equal [], convenes.call(calendar([], [], Time.new(2026, 11, 16, 15, 1), "2026-11-16T15:00:00"))
  end

  def test_an_empty_schedule_still_lists_this_week_and_the_two_before
    cal = calendar([], [], FRIDAY, nil)
    assert_equal %w[2026-10-26 2026-11-02 2026-11-09], cal["weeks"].map { |w| w["week_date"] }
    assert_equal "2026-11-09", cal["default_week"]
    assert(cal["weeks"].all? { |w| w["house_pending"].empty? && w["senate_pending"].empty? && w["roll_calls"].zero? })
  end

  def test_weekend_opens_on_the_coming_week_when_it_has_something_listed
    saturday = Date.new(2026, 11, 14)
    assert_equal "2026-11-16", calendar([], [], saturday)["default_week"]
    assert_equal "2026-11-09", calendar([], [], saturday, nil)["default_week"]
    # A recess: the Senate next convenes weeks out, so open on this week.
    assert_equal "2026-11-09", calendar([], [], saturday, "2026-12-07T15:00:00")["default_week"]
  end

  def test_a_weekend_senate_session_keeps_the_page_on_this_week
    sunday = Date.new(2026, 11, 15)
    cal = calendar([item("house", "a", week: "2026-11-16"), item("senate", "d")], [], sunday, "2026-11-15T13:00:00")
    assert_equal "2026-11-09", cal["default_week"]
    this_week = week(cal, "2026-11-09")
    assert_equal ["Sun", "1 p.m. ET"], this_week["days"].last.values_at("weekday", "convene")
    assert_equal ["d"], this_week["senate_pending"].map { |i| i["item_id"] }
    assert_equal ["a"], week(cal, "2026-11-16")["house_pending"].flat_map { |g| g["items"].map { |i| i["item_id"] } }
    # Once that session has convened, open on next week with the motions.
    later = calendar([item("house", "a", week: "2026-11-16"), item("senate", "d")], [],
                     Time.new(2026, 11, 15, 13, 30), "2026-11-15T13:00:00")
    assert_equal "2026-11-16", later["default_week"]
    assert_equal ["d"], week(later, "2026-11-16")["senate_pending"].map { |i| i["item_id"] }
    assert_nil week(later, "2026-11-09")["days"].last["convene"]
  end

  def test_without_a_convene_time_cloture_motions_go_in_the_opening_week
    saturday = Date.new(2026, 11, 14)
    cal = calendar([item("house", "a", week: "2026-11-16"), item("senate", "d")], [], saturday, nil)
    assert_equal "2026-11-16", cal["default_week"]
    assert_equal ["d"], week(cal, "2026-11-16")["senate_pending"].map { |i| i["item_id"] }
  end

  def test_a_day_spanning_two_sessions_lists_the_earlier_session_first
    v1 = vote("a", "2027-01-03", "house", 700).merge("congress" => 119, "session" => 2)
    v2 = vote("b", "2027-01-03", "house", 1).merge("congress" => 120, "session" => 1)
    cal = calendar([], [v2, v1], Date.new(2027, 1, 4), nil)
    sunday = week(cal, "2026-12-28")["days"].last
    assert_equal ["/votes/a/", "/votes/b/"], sunday["house"].map { |v| v["url"] }
  end

  def test_a_house_week_without_a_date_is_skipped
    view = { "house_weeks" => [{ "week_date" => nil, "groups" => [] }], "upcoming_senate" => [] }
    cal = Yan.schedule_calendar(view, [], FRIDAY, nil)
    assert_equal "2026-11-09", cal["weeks"].last["week_date"]
  end
end

class PartyMajoritiesTest < Minitest::Test
  # A roll call with each caucus's Yea-Nay split, as votes.json carries it.
  def vote(chamber, key, d, r, carried: true, congress: 119, date: "2026-11-10")
    { "congress" => congress, "chamber" => chamber, "vote_date" => date, "carried" => carried,
      "procedure" => key && { "key" => key },
      "d_caucus_yeas" => d[0], "d_caucus_nays" => d[1], "r_caucus_yeas" => r[0], "r_caucus_nays" => r[1] }
  end

  def row(doc, chamber, key)
    doc["chambers"].find { |c| c["chamber"] == chamber }["rows"].find { |r| r["key"] == key }
  end

  def party(r, p)
    r["parties"].find { |x| x["party"] == p }
  end

  def test_opposite_sides_count_whose_majority_matched_the_result
    doc = Yan.party_majorities([
      vote("house", "passage", [200, 10], [5, 210], carried: true),   # D Yea, R Nay, carried: D matched
      vote("house", "passage", [200, 10], [5, 210], carried: false),  # same split, rejected: R matched
      vote("house", "passage", [3, 200], [210, 1], carried: true),    # D Nay, R Yea, carried: R matched
      vote("house", "passage", [200, 0], [200, 0], carried: true)     # both Yea: same side
    ])
    r = row(doc, "house", "passage")
    assert_equal [4, 3, 1], [r["roll_calls"], r["opposed"], r["agreed"]]
    assert_equal [1, 2], %w[D R].map { |p| party(r, p)["matched"] }
    assert_equal [33.3, 66.7], %w[D R].map { |p| party(r, p)["matched_pct"] }
    assert_equal %w[Democratic Republican].map { |n| "#{n} caucus" }, r["parties"].map { |x| x["name"] }
  end

  def test_a_tie_the_vice_president_broke_goes_by_the_official_result
    # 50-50: the Vice President isn't on the roll, so the caucus counts tie overall;
    # the result says the question carried, so the Yea majority's position matched.
    doc = Yan.party_majorities([vote("senate", "nomination", [0, 47], [50, 3], carried: true)])
    r = row(doc, "senate", "nomination")
    assert_equal [1, 0], [r["opposed"], r["agreed"]]
    assert_equal [0, 1], %w[D R].map { |p| party(r, p)["matched"] }
  end

  def test_unity_counts_votes_with_the_caucus_majority_where_it_had_one
    doc = Yan.party_majorities([
      vote("senate", "nomination", [40, 7], [50, 0]),
      vote("senate", "nomination", [20, 20], [1, 49]) # D even split: none of D's votes count
    ])
    r = row(doc, "senate", "nomination")
    d = party(r, "D")
    assert_equal [40, 47, 85.1], [d["with"], d["cast"], d["with_pct"]]
    rep = party(r, "R")
    assert_equal [99, 100, 99.0], [rep["with"], rep["cast"], rep["with_pct"]]
    # Both majorities voted Yea on the first; the even split leaves the second on neither side.
    assert_equal [0, 1], [r["opposed"], r["agreed"]]
  end

  def test_no_yes_or_no_result_or_no_majority_counts_on_neither_side
    doc = Yan.party_majorities([
      vote("house", nil, [0, 0], [0, 0], carried: nil),           # a quorum call
      vote("house", nil, [200, 10], [5, 210], carried: nil)       # no yes-or-no result
    ])
    r = row(doc, "house", "procedural")
    assert_equal [2, 0, 0], [r["roll_calls"], r["opposed"], r["agreed"]]
    assert_nil party(r, "D")["matched_pct"]
    # Unity doesn't need a result: the second roll call still counts.
    assert_equal [200, 210], [party(r, "D")["with"], party(r, "D")["cast"]]
  end

  def test_caucus_sides_one_definition_for_the_filter_and_the_page
    assert_equal "opposite", Yan.caucus_sides(vote("house", nil, [200, 10], [5, 210]))
    assert_equal "same", Yan.caucus_sides(vote("house", nil, [200, 0], [190, 20], carried: false))
    assert_nil Yan.caucus_sides(vote("house", nil, [100, 100], [5, 210]))           # D even split
    assert_nil Yan.caucus_sides(vote("house", nil, [0, 0], [0, 0]))                 # a quorum call
    assert_nil Yan.caucus_sides(vote("house", nil, [200, 10], [5, 210], carried: nil)) # no yes-or-no result
    assert_nil Yan.caucus_sides({ "carried" => true })                               # before the export has the counts
  end

  def test_rows_are_all_roll_calls_then_kinds_with_any_in_order
    doc = Yan.party_majorities([
      vote("house", "cloture", [1, 0], [0, 1]),
      vote("house", "passage", [1, 0], [0, 1]),
      vote("senate", "amendment", [1, 0], [0, 1])
    ])
    house = doc["chambers"].first
    assert_equal %w[all passage procedural], house["rows"].map { |r| r["key"] }
    assert_equal ["All roll calls", "Passage", "Procedural and other"], house["rows"].map { |r| r["label"] }
    assert_equal 2, house["rows"].first["opposed"]
    assert_equal %w[House Senate], doc["chambers"].map { |c| c["name"] }
  end

  def test_only_the_newest_congress_and_a_chamber_with_none_is_left_out
    doc = Yan.party_majorities([
      vote("senate", "passage", [1, 0], [0, 1], congress: 119, date: "2026-12-01"),
      vote("house", "passage", [1, 0], [0, 1], congress: 120, date: "2027-01-07"),
      vote("house", "passage", [1, 0], [0, 1], congress: 120, date: "2027-01-09")
    ])
    assert_equal 120, doc["congress"]
    assert_equal %w[house], doc["chambers"].map { |c| c["chamber"] }
    assert_equal %w[2027-01-07 2027-01-09], [doc["first_date"], doc["last_date"]]
  end

  def test_with_commas_filter_groups_thousands
    f = Object.new.extend(Yan::Filters)
    assert_equal ["0", "999", "1,000", "280,512"], [0, 999, 1000, 280_512].map { |n| f.with_commas(n) }
  end

  def test_nothing_before_the_export_carries_caucus_counts
    assert_nil Yan.party_majorities([])
    assert_nil Yan.party_majorities([{ "congress" => 119, "chamber" => "house", "vote_date" => "2026-11-10" }])
  end
end

class TrendsTest < Minitest::Test
  # One trends.json row: [opposed, agreed] roll calls with both majorities, and
  # [Not Voting, all] member positions; margins, roll calls in each of the five
  # margin ranges, left out as before the export carried them.
  def month(chamber, ym, roll_calls, majorities, positions, congress: 119, margins: nil)
    row = { "congress" => congress, "chamber" => chamber, "month" => "#{ym}-01", "roll_calls" => roll_calls,
            "both_majorities_votes" => majorities.sum, "majorities_opposed_votes" => majorities[0],
            "majorities_agreed_votes" => majorities[1],
            "member_positions" => positions[1], "not_voting_positions" => positions[0] }
    return row unless margins

    row.merge("margin_votes" => margins.sum).merge(Yan::TREND_MARGINS.map(&:first).zip(margins).to_h)
  end

  def test_margins_wait_for_the_export_to_carry_them
    refute Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175])])["margins"]
    assert Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175], margins: [1, 1, 1, 1, 1])])["margins"]
  end

  def test_margin_bands_are_shares_of_the_roll_calls_counted
    doc = Yan.trends([
      month("house", "2025-01", 9, [3, 1], [20, 2175], margins: [1, 3, 0, 2, 2]),
      month("house", "2025-03", 2, [1, 1], [4, 870], margins: [0, 0, 0, 0, 1])
    ])
    house = chamber(doc, "house")
    jan, feb, mar = house["months"]
    assert_equal [1, 2, 3, 4, 5], jan["margin_bands"].map { |b| b["band"] }
    assert_equal [12.5, 37.5, 0.0, 25.0, 25.0], jan["margin_bands"].map { |b| b["pct"] }
    assert_equal "Jan. 2025: 1 by 1 member, 3 by 2 to 5 members, 0 by 6 to 10 members, " \
                 "2 by 11 to 25 members, 2 by more than 25 members", jan["margin_tip"]
    assert_equal [0.0] * 5, feb["margin_bands"].map { |b| b["pct"] }
    assert_equal "Feb. 2025: no roll calls counted", feb["margin_tip"]
    assert_equal [0, 0, 0, 0, 100.0], mar["margin_bands"].map { |b| b["pct"] }
    assert_equal 9, house["totals"]["margin_votes"]
    assert_equal [1, 3, 0, 2, 3], house["margin_totals"].map { |b| b["count"] }
    assert_equal ["1 member", "More than 25 members"], house["margin_totals"].values_at(0, 4).map { |b| b["label"] }
  end

  def chamber(doc, name)
    doc["chambers"].find { |c| c["chamber"] == name }
  end

  def test_nothing_before_the_export
    assert_nil Yan.trends(nil)
    assert_nil Yan.trends([])
  end

  def test_house_comes_first_and_months_between_roll_calls_are_filled_in
    doc = Yan.trends([
      month("senate", "2025-01", 4, [1, 1], [10, 400]),
      month("house", "2025-03", 2, [1, 1], [4, 870]),
      month("house", "2025-01", 5, [3, 1], [20, 2175])
    ])
    assert_equal %w[house senate], doc["chambers"].map { |c| c["chamber"] }
    house = chamber(doc, "house")
    assert_equal ["Jan. 2025", "Feb. 2025", "March 2025"], house["months"].map { |r| r["name"] }
    feb = house["months"][1]
    assert_equal [0, 0, 0], feb.values_at("roll_calls", "both_majorities_votes", "member_positions")
    assert_equal [0.0, 0.0, nil, 0.0], feb.values_at("opposed_pct", "agreed_pct", "not_voting_pct", "not_voting_height")
    assert_equal "Feb. 2025: no roll calls with both majorities", feb["majority_tip"]
    assert_equal "Feb. 2025: no roll calls", feb["not_voting_tip"]
    assert_equal 7, house["totals"]["roll_calls"]
    assert_equal ["Jan. 2025", "March 2025"], house.values_at("first", "last")
  end

  def test_majority_columns_are_full_height_shares
    r = chamber(Yan.trends([month("house", "2025-01", 5, [3, 1], [20, 2175])]), "house")["months"].first
    assert_equal [75.0, 25.0], r.values_at("opposed_pct", "agreed_pct")
    assert_equal "Jan. 2025: 3 on opposite sides, 1 on the same side", r["majority_tip"]
  end

  def test_a_lone_roll_call_on_either_side_keeps_a_sliver
    r = chamber(Yan.trends([month("house", "2025-01", 2001, [2000, 1], [0, 1])]), "house")["months"].first
    assert_equal [99.9, 0.1], r.values_at("opposed_pct", "agreed_pct")
    r = chamber(Yan.trends([month("house", "2025-01", 2001, [1, 2000], [0, 1])]), "house")["months"].first
    assert_equal [0.1, 99.9], r.values_at("opposed_pct", "agreed_pct")
    r = chamber(Yan.trends([month("house", "2025-01", 3, [3, 0], [0, 1])]), "house")["months"].first
    assert_equal [100.0, 0.0], r.values_at("opposed_pct", "agreed_pct")
  end

  def test_not_voting_shares_one_scale_across_chambers
    doc = Yan.trends([
      month("house", "2025-01", 1, [1, 0], [87, 2175]),   # 4.0%
      month("senate", "2025-01", 1, [1, 0], [9, 200])     # 4.5%: the highest, so the top is 5%
    ])
    assert_equal 5, doc["not_voting_top"]
    house = chamber(doc, "house")["months"].first
    assert_equal [4.0, 80.0], house.values_at("not_voting_pct", "not_voting_height")
    assert_equal "Jan. 2025: 87 Not Voting of 2,175 positions (4.0%)", house["not_voting_tip"]
    assert_equal [4.5, 90.0], chamber(doc, "senate")["months"].first.values_at("not_voting_pct", "not_voting_height")
  end

  def test_a_whole_percent_tops_the_scale_at_itself
    assert_equal 7, Yan.trends([month("house", "2025-01", 1, [1, 0], [7, 100])])["not_voting_top"]
  end

  def test_a_chamber_not_shown_doesnt_set_the_scale
    doc = Yan.trends([month("house", "2025-01", 1, [1, 0], [2, 100]), month("joint", "2025-01", 1, [1, 0], [50, 100])])
    assert_equal %w[house], doc["chambers"].map { |c| c["chamber"] }
    assert_equal 2, doc["not_voting_top"]
  end

  def test_the_scale_tops_at_one_percent_or_more
    assert_equal 1, Yan.trends([month("house", "2025-01", 1, [1, 0], [0, 435])])["not_voting_top"]
  end

  def test_a_month_two_congresses_share_is_counted_once_with_both
    doc = Yan.trends([
      month("house", "2027-01", 1, [0, 1], [5, 435], congress: 119),
      month("house", "2027-01", 9, [6, 2], [40, 3915], congress: 120)
    ])
    rows = chamber(doc, "house")["months"]
    assert_equal 1, rows.size
    assert_equal [10, 9, 6, 3, 4350, 45],
                 rows.first.values_at("roll_calls", "both_majorities_votes", "majorities_opposed_votes",
                                      "majorities_agreed_votes", "member_positions", "not_voting_positions")
  end
end

class VoteVolumeTest < Minitest::Test
  include SiteBuild

  def vote(chamber, date, key)
    { "chamber" => chamber, "vote_date" => date, "procedure" => key && { "key" => key } }
  end

  def test_kinds_group_procedure_keys_and_default_to_procedural
    assert_equal "passage", Yan.vote_kind("suspend")
    assert_equal "passage", Yan.vote_kind("veto_override")
    assert_equal "passage", Yan.vote_kind("expel")
    assert_equal "passage", Yan.vote_kind("censure")
    assert_equal "amendment", Yan.vote_kind("amendment")
    assert_equal "nomination", Yan.vote_kind("nomination")
    assert_equal "procedural", Yan.vote_kind("cloture")
    assert_equal "procedural", Yan.vote_kind("rule")
    assert_equal "procedural", Yan.vote_kind(nil) # a question with no definition
  end

  def test_every_grouped_key_is_in_procedures_yml
    keys = ProcedureTest::PROCEDURES["questions"].map { |q| q["key"] }
    assert_empty Yan::VOTE_KINDS.flat_map { |k| k["procedures"] } - keys
  end

  def test_weeks_run_monday_to_sunday_and_empty_weeks_are_kept
    vol = Yan.vote_volume([
      vote("senate", "2026-11-09", "cloture"),    # Monday
      vote("senate", "2026-11-15", "nomination"), # Sunday: same week
      vote("house", "2026-10-28", "passage")      # two weeks earlier
    ])
    assert_equal "2026-10-26", vol["first_week"]
    assert_equal "2026-11-09", vol["last_week"]
    house, senate = vol["chambers"]
    assert_equal %w[2026-10-26 2026-11-02 2026-11-09], senate["weeks"].map { |w| w["start"] }
    assert_equal [0, 0, 2], senate["weeks"].map { |w| w["total"] }
    assert_equal [1, 0, 0], house["weeks"].map { |w| w["total"] }
    assert_equal "Week of Nov. 2, 2026: no roll calls", senate["weeks"][1]["summary"]
    assert_equal "Week of Nov. 9, 2026: 2 roll calls · Nominations 1 · Procedural and other 1",
                 senate["weeks"][2]["summary"]
  end

  def test_segments_stack_from_the_bottom_in_kind_order_on_a_shared_scale
    votes = Array.new(3) { vote("house", "2026-11-10", "passage") } +
            Array.new(2) { vote("house", "2026-11-10", "recommit") } +
            Array.new(4) { vote("senate", "2026-11-10", "nomination") }
    vol = Yan.vote_volume(votes)
    assert_equal 5, vol["y_ticks"].last["value"] # busiest week 5, ticks of 5
    house = vol["chambers"].first["weeks"].first["segments"]
    # 40 units a vote; each segment gives up 1 unit to the gap above it.
    assert_equal [{ "kind" => "passage", "y" => 81.0, "h" => 119.0 },
                  { "kind" => "procedural", "y" => 1.0, "h" => 79.0 }], house
    assert_equal({ "passage" => 0, "amendment" => 0, "nomination" => 4, "procedural" => 0 },
                 vol["chambers"].last["totals"])
  end

  def test_a_chamber_with_no_votes_is_left_out_and_no_votes_means_no_chart
    assert_equal ["senate"], Yan.vote_volume([vote("senate", "2026-11-10", "cloture")])["chambers"].map { |c| c["chamber"] }
    assert_nil Yan.vote_volume([])
  end

  def test_month_ticks_label_january_with_its_year_and_july
    vol = Yan.vote_volume([vote("house", "2025-06-02", "passage"), vote("house", "2026-01-06", "passage")])
    assert_equal ["July", "Jan. 2026"], vol["x_ticks"].map { |t| t["label"] }.compact
    assert_equal 7, vol["x_ticks"].size # July through January
  end

  def test_a_small_segment_stays_above_the_baseline_and_inside_the_chart
    votes = [vote("house", "2026-11-10", "passage")] + Array.new(399) { vote("house", "2026-11-10", "recommit") }
    segments = Yan.vote_volume(votes)["chambers"].first["weeks"].first["segments"]
    assert_equal({ "kind" => "passage", "y" => 199.0, "h" => 1 }, segments.first) # half a unit tall by its count
    segments.each { |s| assert_operator s["y"] + s["h"], :<=, Yan::VOLUME_HEIGHT }
    # Last in a stack that reaches the top: the 1-unit minimum stops at the chart's edge.
    votes = Array.new(399) { vote("house", "2026-11-10", "passage") } + [vote("house", "2026-11-10", "recommit")]
    assert_equal 0, Yan.vote_volume(votes)["chambers"].first["weeks"].first["segments"].last["y"]
  end

  def test_tick_steps_grow_with_the_busiest_week
    { 20 => [0, 5, 10, 15, 20], 21 => [0, 10, 20, 30], 50 => [0, 10, 20, 30, 40, 50], 51 => [0, 20, 40, 60] }.each do |n, ticks|
      vol = Yan.vote_volume(Array.new(n) { vote("house", "2026-11-10", "passage") })
      assert_equal ticks, vol["y_ticks"].map { |t| t["value"] }
      # Evenly spaced, from the baseline up to the top edge.
      assert_equal ticks.map { |t| (Yan::VOLUME_HEIGHT * (1 - t.to_f / ticks.last)).round(1) }, vol["y_ticks"].map { |t| t["y"] }
    end
  end

  def test_the_week_of_dec_29_holds_the_january_tick
    vol = Yan.vote_volume([vote("house", "2025-12-29", "passage"), vote("house", "2026-01-06", "passage")])
    assert_equal [{ "pct" => 0.0, "label" => "Jan. 2026" }], vol["x_ticks"]
  end

  def test_activity_page_with_one_chamber_has_one_chart_and_no_shared_scale_note
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])["/activity/index.html"]
    assert_equal 1, html.scan('<figure class="vol"').size
    refute_includes html, "Both charts use the same scale"
  end

  def test_activity_page_draws_a_column_per_week_with_a_table
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])["/activity/index.html"]
    assert_equal 1, html.scan('<g class="wk"').size
    assert_includes html, "Show the House table by week"
    # The top gridline sits inside the chart, not 1px above it where it would be clipped.
    assert_includes html, '<rect class="grid" x="0" y="0"'
    # No policy_area in this export yet, so no policy area section.
    refute_includes html, "By policy area"
  end

  def test_activity_page_splits_into_tab_panels_and_points_to_the_schedule
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])["/activity/index.html"]
    assert_equal %w[overview votes], html.scan(/data-panel-tab="(\w+)"/).flatten
    assert_match %r{<div id="overview" data-panel>\s*<section class="section" aria-labelledby="totals-h">}, html
    # Kinds of vote moves to the Votes panel.
    assert_match %r{<div id="votes" data-panel>\s*<section class="section" aria-labelledby="kinds-h">}, html
    # Hearings and closed meetings are on /schedule/: links to their old
    # sections here land on a line that says so, outside the panels.
    head = html[%r{<section class="vote-head">.*?</section>}m]
    %w[committees hearings closed].each { |id| assert_includes head, %(id="#{id}"), id }
    assert_includes head, '<a class="link" href="/schedule/#committees">Schedule</a>'
    assert_includes html, '<script src="/assets/js/tabs.js" defer></script>'
  end
end

class PolicyVolumeTest < Minitest::Test
  include SiteBuild

  def vote(chamber, area, key = "passage", bill_type: "hr", measure: nil)
    { "chamber" => chamber, "vote_date" => "2026-11-10", "bill_type" => bill_type, "measure_number" => measure,
      "policy_area" => area, "procedure" => { "key" => key } }
  end

  def test_rows_for_votes_with_no_area
    assert_equal "Health", Yan.policy_row(vote("house", "Health"))
    assert_equal "Not yet assigned", Yan.policy_row(vote("house", nil))
    assert_equal "Not yet assigned", Yan.policy_row(vote("house", ""))
    # Cloture on a nomination counts with nominations, not under "No bill recorded".
    assert_equal "Nominations", Yan.policy_row(vote("senate", nil, "cloture", bill_type: nil, measure: "PN1181-7"))
    assert_equal "No bill recorded", Yan.policy_row(vote("senate", nil, "waive", bill_type: nil))
    assert_equal "No bill recorded", Yan.policy_row(vote("house", nil, "adjourn", bill_type: nil, measure: "ADJOURN"))
  end

  def test_no_section_until_the_export_carries_policy_area
    assert_nil Yan.policy_volume([{ "chamber" => "house", "vote_date" => "2026-11-10", "bill_type" => "hr" }])
  end

  def test_no_section_when_no_vote_has_an_area_to_draw
    assert_nil Yan.policy_volume([vote("senate", nil, "nomination", bill_type: nil, measure: "PN5"), vote("house", nil)])
  end

  def test_areas_by_total_on_a_shared_scale_with_unassigned_rows_counted_not_drawn
    votes = Array.new(2) { vote("house", "Taxation") } + [vote("senate", "Taxation", "cloture")] +
            Array.new(4) { vote("house", "Health", "amendment") } + [vote("senate", "Armed Forces", "rule")] +
            Array.new(9) { vote("senate", nil, "nomination", bill_type: nil, measure: "PN5") } +
            [vote("house", nil)]
    pv = Yan.policy_volume(votes)
    house, senate = pv["chambers"]
    # Health 4 and Taxation 3 (both chambers), then Armed Forces 1; ties would go by name.
    assert_equal ["Health", "Taxation", "Armed Forces"], house["rows"].map { |r| r["area"] }
    assert_equal 3, pv["area_count"]
    # The largest drawn bar is House Health (4); the 9 nominations don't set the scale.
    assert_equal [100.0, 50.0, 0.0], house["rows"].map { |r| r["pct"] }
    assert_equal [0.0, 25.0, 25.0], senate["rows"].map { |r| r["pct"] }
    assert_equal [{ "kind" => "procedural", "pct" => 100.0 }], senate["rows"][1]["segments"]
    assert_equal "Taxation, Senate: 1 roll call · Procedural and other 1", senate["rows"][1]["summary"]
    assert_equal "Armed Forces, House: no roll calls", house["rows"][2]["summary"]
    assert_equal [{ "area" => "Nominations", "counts" => "Senate 9" }, { "area" => "Not yet assigned", "counts" => "House 1" }],
                 pv["other"]
    assert_equal ["Health", "Taxation", "Armed Forces", "Nominations", "Not yet assigned"], pv["table"].map { |t| t["area"] }
    assert_equal({ "area" => "Taxation", "house" => 2, "senate" => 1, "total" => 3 }, pv["table"][1])
    # The legend has only kinds drawn on some area's bar: nominations have no area.
    assert_equal %w[passage amendment procedural], pv["kinds"].map { |k| k["key"] }
  end

  def test_activity_page_bars_match_the_area_table_with_zero_for_a_chamber_with_none
    areas = { "house" => [*%w[Health Health Health Taxation Taxation], nil], "senate" => %w[Taxation Taxation Energy] }
    fields = areas.flat_map { |chamber, list| list.map { |area| { "chamber" => chamber, "policy_area" => area } } } +
             # A Senate nomination and a Senate vote that records no bill.
             [{ "chamber" => "senate", "bill_type" => nil, "measure_number" => "PN5" }, { "chamber" => "senate", "bill_type" => nil }]
    votes = fields.each_with_index.map do |f, i|
      # Each on its own bill, so each counts under its own area.
      [EscapingTest::VOTE.merge("vote_id" => "#{f["chamber"][0]}119-1-#{i + 1}", "roll_number" => i + 1, "bill_number" => (i + 1).to_s).merge(f),
       EscapingTest::DOC]
    end
    pages = build_site([EscapingTest::MEMBER], votes, files: "*.{html,json}")
    html = pages["/activity/index.html"]
    # Each bar's count is the number of rows activity.js lists for it.
    listed = JSON.parse(pages.fetch("/activity/rollcalls.json"))["votes"]
    weeks = html.scan(/data-chamber="(\w+)" data-week="([^"]*)"[^>]*data-total="(\d+)"/)
    assert_equal %w[house senate], weeks.map(&:first).uniq
    weeks.each { |c, w, n| assert_equal n.to_i, listed.count { |v| v["c"] == c && v["w"] == w }, [c, w] }
    section = html[/<section class="section" aria-labelledby="area-h">.*?<\/section>/m]
    bars = section.scan(/data-chamber="(\w+)" data-area="([^"]*)"[^>]*data-total="(\d+)"/)
    bars.each { |c, a, n| assert_equal n.to_i, listed.count { |v| v["c"] == c && v["a"] == a }, [c, a] }
    rows = section.scan(%r{<tr><th scope="row">(?:<a class="link" href="[^"]*">)?([^<]*)(?:</a>)?</th><td class="r">(\d+)</td><td class="r">(\d+)</td><td class="r">(\d+)</td></tr>})
    # Taxation 4, Health 3, Energy 1: each area's House and Senate bars carry the counts in its table row, in the same order.
    # The votes with no area get table rows last but no bars, and are counted under the chart instead.
    assert_equal [["Taxation", "2", "2", "4"], ["Health", "3", "0", "3"], ["Energy", "0", "1", "1"],
                  ["Nominations", "0", "1", "1"], ["No bill recorded", "0", "1", "1"], ["Not yet assigned", "1", "0", "1"]], rows
    assert_equal rows[0, 3].flat_map { |a, h, s, _| [["house", a, h], ["senate", a, s]] }, bars
    assert_includes section.gsub(/\s+/, " "), "Not drawn above, as no policy area is recorded for them: " \
                                                "Nominations (Senate 1); No bill recorded (Senate 1); Not yet assigned (House 1)."
    # Areas with a page link to it; the rows with no area have none.
    assert_includes section, %(<th scope="row"><a class="link" href="/policy-areas/taxation/">Taxation</a></th>)
    assert_includes section, %(<th scope="row">Nominations</th>)
    assert_includes section, %(<a class="link" href="/policy-areas/">Policy areas</a>)
  end

  def test_activity_page_escapes_area_names
    v = EscapingTest::VOTE.merge("policy_area" => %q(Arts & "Culture" <x>))
    html = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]])["/activity/index.html"]
    assert_includes html, "By policy area"
    assert_includes html, "Arts &amp; &quot;Culture&quot; &lt;x&gt;"
    refute_includes html, "<x>"
  end
end

# /policy-areas/ and a page per area (Yan.policy_areas).
class PolicyAreasTest < Minitest::Test
  include SiteBuild

  def vote(id, chamber, area, number, date, roll, bill_type: "hr", measure: nil, title: "A bill", question: "On Passage")
    { "vote_id" => id, "congress" => 119, "chamber" => chamber, "session" => 2, "roll_number" => roll,
      "vote_date" => date, "vote_time_et" => "#{date}T12:00:00", "bill_type" => bill_type,
      "bill_number" => (number.to_s if bill_type), "measure_number" => measure,
      "measure_label" => measure || "H.R. #{number}", "measure_title" => title, "policy_area" => area,
      "question" => question, "url" => "/votes/119/#{chamber}/2/#{roll}/", "chamber_name" => chamber.capitalize }
  end

  def test_slug_and_url
    assert_equal "/policy-areas/science-technology-communications/", Yan.policy_area_url("Science, Technology, Communications")
    assert_nil Yan.policy_area_url("&&")
    assert_nil Yan.policy_area_url(nil)
  end

  def test_measures_once_each_newest_roll_call_first_by_area_alphabetically
    votes = [
      vote("h1", "house", "Taxation", 1, "2026-11-01", 10, title: ""),
      vote("h2", "house", "Taxation", 1, "2026-11-03", 12, title: "Tax Act"),
      vote("s1", "senate", "Taxation", 1, "2026-11-05", 4, title: "Tax Act"),
      vote("h3", "house", "Taxation", 2, "2026-11-04", 13),
      vote("h4", "house", "Health", 3, "2026-11-02", 11),
      # No page: a nomination, a vote that records no bill, a bill with no area yet.
      vote("s2", "senate", nil, nil, "2026-11-05", 5, bill_type: nil, measure: "PN5"),
      vote("s3", "senate", nil, nil, "2026-11-05", 6, bill_type: nil),
      vote("h5", "house", "", 4, "2026-11-05", 14)
    ]
    areas = Yan.policy_areas(Yan.measure_areas(votes))
    assert_equal %w[Health Taxation], areas.map { |a| a["area"] }
    tax = areas.last
    assert_equal({ "slug" => "taxation", "url" => "/policy-areas/taxation/", "measure_count" => 2, "roll_calls" => 4,
                   "house" => 3, "senate" => 1 }, tax.slice("slug", "url", "measure_count", "roll_calls", "house", "senate"))
    assert_equal [119], tax["congresses"].map { |c| c["congress"] }
    rows = tax["congresses"].first["measures"]
    # H.R. 1's latest roll call (Senate, Nov. 5) is newer than H.R. 2's (Nov. 4).
    assert_equal ["H.R. 1", "H.R. 2"], rows.map { |m| m["measure_label"] }
    # Its title is the first one not blank, and its latest roll call the Senate's.
    assert_equal "s1", rows.first["latest"]["vote_id"]
    assert_equal ["Tax Act", 3, 2, 1], rows.first.values_at("title", "roll_calls", "house", "senate")
    refute rows.first.key?("sort")
  end

  # CRS moved H.R. 1 from Health to Taxation: it's listed once, under Taxation,
  # with all three roll calls, including the one with no area recorded.
  def test_a_measure_goes_under_the_area_on_its_latest_roll_call_that_has_one
    votes = [vote("h1", "house", "Health", 1, "2026-11-01", 10),
             vote("h2", "house", "Taxation", 1, "2026-11-02", 11),
             vote("h3", "house", nil, 1, "2026-11-03", 12)]
    areas = Yan.policy_areas(Yan.measure_areas(votes))
    assert_equal [["Taxation", 1, 3]], areas.map { |a| a.values_at("area", "measure_count", "roll_calls") }
    assert_equal "h3", areas.first["congresses"].first["measures"].first["latest"]["vote_id"]
  end

  def test_caucus_majority_sides_count_every_roll_call_in_the_area
    split = { "carried" => true, "d_caucus_yeas" => 200, "d_caucus_nays" => 5, "r_caucus_yeas" => 3, "r_caucus_nays" => 210 }
    same = split.merge("r_caucus_yeas" => 210, "r_caucus_nays" => 3)
    votes = [vote("h1", "house", "Health", 1, "2026-11-01", 10).merge(split),
             vote("s1", "senate", "Health", 1, "2026-11-02", 3).merge(same),
             vote("h2", "house", "Health", 2, "2026-11-03", 11).merge(split),
             vote("h3", "house", "Health", 3, "2026-11-04", 12).merge(split, "carried" => nil), # neither side
             vote("h4", "house", "Taxation", 4, "2026-11-05", 13)]                             # no caucus counts
    areas = Yan.policy_areas(Yan.measure_areas(votes))
    assert_equal [["Health", 4, 2, 1], ["Taxation", 1, 0, 0]],
                 areas.map { |a| a.values_at("area", "roll_calls", "opposed", "agreed") }
  end

  def test_ties_go_by_chamber_then_vote_id_and_congresses_run_newest_first
    a = vote("h7", "house", "Health", 7, "2026-11-01", 5).merge("vote_time_et" => nil)
    b = vote("s7", "senate", "Health", 7, "2026-11-01", 5).merge("vote_time_et" => nil)
    old = vote("h118", "house", "Health", 9, "2024-05-01", 3).merge("congress" => 118)
    [[a, b, old], [old, b, a]].each do |votes|
      area = Yan.policy_areas(Yan.measure_areas(votes)).first
      assert_equal [119, 118], area["congresses"].map { |c| c["congress"] }
      assert_equal "s7", area["congresses"].first["measures"].first["latest"]["vote_id"]
    end
  end

  def test_area_page_rows_name_the_question_and_both_chambers
    house = EscapingTest::VOTE.merge("policy_area" => "Health", "measure_label" => "H.R. 1", "bill_number" => "1",
                                     "question" => "On Motion to Suspend the Rules and Pass", "yea_count" => 394, "nay_count" => 6)
    senate = house.merge("vote_id" => "s119-1-0002", "chamber" => "senate", "roll_number" => 2, "vote_date" => "2025-01-04",
                         "question" => "On the Motion to Proceed", "result" => "Motion to Proceed Rejected",
                         "yea_count" => 48, "nay_count" => 51)
    page = build_site([EscapingTest::MEMBER], [[senate, EscapingTest::DOC], [house, EscapingTest::DOC]])
           .fetch("/policy-areas/health/index.html")
    assert_includes page, "1 measure · 2 roll calls (House 1, Senate 1)"
    assert_includes page, "H.R. 1 · 2 roll calls: House 1, Senate 1"
    assert_includes page, %(Latest roll call: <a class="link" href="/votes/119/senate/1/2/">Senate, Jan. 4, 2025</a> · On the Motion to Proceed · Motion to Proceed Rejected · 48–51)
    senate_only = build_site([EscapingTest::MEMBER], [[senate, EscapingTest::DOC]]).fetch("/policy-areas/health/index.html")
    assert_includes senate_only, "1 measure · 1 roll call in the Senate"
  end

  def test_pages_link_from_index_activity_home_votes_list_and_vote_page
    v = EscapingTest::VOTE.merge("policy_area" => %q(Arts & "Culture" <x>), "measure_label" => "H.R. 1",
                                 "bill_number" => "1")
    built = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]])
    page = without_footer(built.fetch("/policy-areas/arts-culture-x/index.html"))
    assert_includes page, '<a href="/explore/" aria-current="page">Explore</a>'
    assert_includes page, %(<h1 class="vote-h">Arts &amp; &quot;Culture&quot; &lt;x&gt;</h1>)
    assert_includes page, "1 measure · 1 roll call in the House"
    assert_includes page, %(<h2 id="c-119" class="section-h sm">119th Congress</h2>)
    assert_includes page, %(<a class="link" href="/bills/119/hr-1/">A bill to name the &quot;KK&quot; &lt;kk&gt; O&#39;Kay &amp; Co Post Office</a>)
    assert_includes page, %(Latest roll call: <a class="link" href="/votes/119/house/1/1/">House, Jan. 3, 2025</a>)
    refute_includes page, "<x>"
    refute_includes page, "<kk>"
    refute_includes page, "rules (resolutions"
    index = built.fetch("/policy-areas/index.html")
    assert_includes index, %(<a class="link" href="/policy-areas/arts-culture-x/">Arts &amp; &quot;Culture&quot; &lt;x&gt;</a>)
    assert_includes built.fetch("/activity/index.html"), %(href="/policy-areas/arts-culture-x/")
    assert_includes built.fetch("/index.html"), '<li><a href="/policy-areas/">'
    assert_includes built.fetch("/votes/index.html"), 'href="/policy-areas/"'
    # No caucus Yeas and Nays in this export: no caucus majority filter or columns.
    refute_includes built.fetch("/votes/index.html"), 'id="v-sides"'
    refute_includes index, "Caucus majorities"
    assert_includes built.fetch("/votes/119/house/1/1/index.html"),
                    %(Policy area: <a class="link" href="/policy-areas/arts-culture-x/">Arts &amp; &quot;Culture&quot; &lt;x&gt;</a>)
  end

  def test_rules_note_on_the_congress_page_only
    v = EscapingTest::VOTE.merge("policy_area" => "Congress", "measure_label" => "H.Res. 1", "bill_type" => "hres", "bill_number" => "1")
    page = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]]).fetch("/policy-areas/congress/index.html")
    assert_includes page, "rules (resolutions setting how a measure is debated) under this policy area"
    assert_includes page, %(<a class="link" href="https://www.congress.gov/bill/119th-congress/house-resolution/5">H.Res. 5</a>)
  end

  def test_no_area_yet_leaves_the_links_out
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    assert_includes built.fetch("/policy-areas/index.html"), "None listed yet."
    refute_includes without_footer(built.fetch("/votes/index.html")), 'href="/policy-areas/"'
    refute_includes built.fetch("/votes/119/house/1/1/index.html"), "Policy area:"
    assert_equal ["/policy-areas/index.html"], built.keys.grep(%r{\A/policy-areas/})
  end
end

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
    %w[Introduced\ by Latest\ action Path\ of Official\ sources].each { |s| refute_includes page, s }
  end
end

# Resolutions about a member, from _data/member_resolutions.yml (Yan.member_resolutions).
class MemberResolutionsTest < Minitest::Test
  include SiteBuild

  ENTRY = { "congress" => 119, "bill_type" => "hres", "bill_number" => 10, "kind" => "censure",
            "bioguide_id" => "A000001" }.freeze

  def vote(id, number, roll, date, question, result, title: "Censuring Representative A")
    { "vote_id" => id, "congress" => 119, "chamber" => "house", "session" => 1, "roll_number" => roll,
      "vote_date" => date, "bill_type" => "hres", "bill_number" => number.to_s, "measure_label" => "H.Res. #{number}",
      "measure_title" => title, "question" => question, "result" => result,
      "url" => "/votes/119/house/1/#{roll}/", "bill_url" => "/bills/119/hres-#{number}/" }
  end

  # Every roll call on a listed resolution, oldest first; resolutions newest
  # first; a resolution no entry names, or one with no roll call, is left out.
  def test_groups_roll_calls_by_resolution_for_each_member
    table = vote("h1", 10, 5, "2025-03-05", "On Motion to Table", "Failed")
    adopt = vote("h2", 10, 6, "2025-03-06", "On Agreeing to the Resolution", "Passed", title: " ")
    later = vote("h3", 20, 9, "2025-09-03", "On Motion to Refer", "Passed", title: "Censuring Representative A again")
    other = vote("h4", 30, 12, "2025-10-01", "On Agreeing to the Resolution", "Passed")
    entries = [ENTRY, ENTRY.merge("bill_number" => 20), ENTRY.merge("bill_number" => 40, "bioguide_id" => "B000002")]
    out = Yan.member_resolutions(entries, [other, adopt, later, table], {})
    assert_equal ["A000001"], out.keys
    rs = out["A000001"]
    assert_equal ["/bills/119/hres-20/", "/bills/119/hres-10/"], rs.map { |r| r["url"] }
    assert_equal ["H.Res. 20", "Censuring Representative A again"], rs[0].values_at("label", "title")
    # The title from the newest roll call that has one.
    assert_equal "Censuring Representative A", rs[1]["title"]
    assert_equal [%w[h1 On\ Motion\ to\ Table Failed], %w[h2 On\ Agreeing\ to\ the\ Resolution Passed]],
                 rs[1]["rows"].map { |r| r.values_at("vote_id", "question", "result") }
    assert_equal({ "url" => "/how/censure/", "label" => "How censure works" }, rs[1]["more"])
    refute rs[1].key?("order")
    assert_equal({}, Yan.member_resolutions(nil, [table], {}))
  end

  def test_each_kind_links_its_explainer
    v = vote("h1", 10, 5, "2025-03-05", "On Agreeing to the Resolution", "Passed")
    more = ->(kind) { Yan.member_resolutions([ENTRY.merge("kind" => kind)], [v], {})["A000001"][0]["more"]["url"] }
    assert_equal ["/how/censure/", "/how/censure/", "/how/expulsion/"], %w[censure reprimand expulsion].map(&more)
  end

  # A typo stops the build, naming the entry and the field, rather than
  # dropping a resolution from a member's page.
  def test_a_malformed_or_repeated_entry_stops_the_build
    bad = {
      "congress" => "119", "bill_type" => "hr", "bill_number" => "10", "kind" => "condemn", "bioguide_id" => "a000001"
    }
    bad.each do |field, value|
      e = assert_raises(ArgumentError) { Yan.member_resolutions([ENTRY, ENTRY.merge(field => value)], [], {}) }
      assert_equal "member_resolutions.yml entry 2: bad #{field}", e.message
    end
    assert_raises(ArgumentError) { Yan.member_resolutions(["G000553"], [], {}) }
    e = assert_raises(ArgumentError) { Yan.member_resolutions([ENTRY, ENTRY.dup], [], {}) }
    assert_equal "member_resolutions.yml entry 2: listed twice", e.message
    # The same resolution about two members is fine.
    Yan.member_resolutions([ENTRY, ENTRY.merge("bioguide_id" => "B000002")], [], {})
  end

  # The committed file lists H.Res. 189 (119th) about G000553; the export
  # here has its two roll calls, under a title with HTML's special characters.
  def test_member_page_lists_the_resolution_and_its_roll_calls
    member = EscapingTest::MEMBER.merge("bioguide_id" => "G000553")
    base = EscapingTest::VOTE.merge("bill_type" => "hres", "bill_number" => "189", "measure_label" => "H.Res. 189",
                                    "measure_title" => %q(Censuring "A" <b> & O'B), "sponsor_bioguide_id" => nil)
    table = base.merge("vote_id" => "h119-1-0060", "roll_number" => 60, "vote_date" => "2025-03-05",
                       "question" => "On Motion to Table", "result" => "Failed")
    adopt = base.merge("vote_id" => "h119-1-0062", "roll_number" => 62, "vote_date" => "2025-03-06",
                       "question" => "On Agreeing to the Resolution", "result" => "Passed")
    doc = EscapingTest::DOC.merge("positions" => { "G000553" => "Nay" },
                                  "against_party_majority" => [{ "bioguide_id" => "G000553", "position" => "Nay" }])
    other = EscapingTest::MEMBER.merge("bioguide_id" => "Z000002")
    built = build_site([member, other], [[adopt, doc], [table, doc.merge("positions" => doc["positions"].merge("Z000002" => "Yea"))]])
    page = built.fetch("/members/G000553/index.html")
    section = page[%r{<section aria-labelledby="resolutions-h".*?</section>}m]
    refute_nil section
    assert_includes section, %(<a class="link" href="/bills/119/hres-189/">H.Res. 189</a> · Censuring &quot;A&quot; &lt;b&gt; &amp; O&#39;B)
    refute_includes section, "<b>"
    rows = section.scan(%r{<li class="small">(.*?)</li>}m).flatten
    assert_equal 2, rows.size
    assert_includes rows[0], %(March 5, 2025</span> · <a class="link" href="/votes/119/house/1/60/">On Motion to Table</a>: Failed)
    assert_includes rows[1], %(<a class="link" href="/votes/119/house/1/62/">On Agreeing to the Resolution</a>: Passed)
    assert_includes section, %(<a class="link" href="/how/censure/">How censure works</a>)
    refute_includes built.fetch("/members/Z000002/index.html"), "resolutions-h"
  end
end

class ActivityListTest < Minitest::Test
  include SiteBuild

  def test_kind_counts_in_kind_order_skipping_none
    assert_equal "passage:4,procedural:5", Yan.kind_counts(Hash.new(0).merge("procedural" => 5, "passage" => 4))
    assert_equal "", Yan.kind_counts(Hash.new(0))
  end

  def test_each_vote_carries_its_filters_and_display_text
    v = { "url" => "/votes/119/senate/2/262/", "chamber" => "senate", "vote_date" => "2026-11-15", "roll_number" => 262,
          "question" => "On the Cloture Motion PN1181-7", "measure_label" => "PN1181-7", "bill_type" => nil,
          "measure_number" => "PN1181-7", "vote_title" => "Anna St. John, to be Judge", "result_label" => "Cloture Motion Agreed to",
          "policy_area" => nil, "procedure" => { "key" => "cloture" } }
    assert_equal [{ "u" => "/votes/119/senate/2/262/", "c" => "senate", "w" => "2026-11-09", "a" => "Nominations",
                    "k" => "procedural", "d" => "Nov. 15, 2026", "r" => 262, "q" => "On the Cloture Motion PN1181-7",
                    "t" => "Anna St. John, to be Judge", "s" => "Cloture Motion Agreed to" }], Yan.activity_votes([v])
    # The measure is added to the question when the question doesn't name it; no area before the export has one.
    h = v.merge("question" => "On Passage", "measure_label" => "H.R. 1", "bill_type" => "hr", "measure_title" => "A bill")
    h.delete("policy_area")
    row = Yan.activity_votes([h]).first
    assert_equal ["On Passage · H.R. 1", "A bill", nil], row.values_at("q", "t", "a")
    # No title (a Speaker election, or a blank one): the question is the title, shown once.
    s = v.merge("question" => "Election of the Speaker", "measure_label" => nil, "measure_number" => nil, "vote_title" => " ")
    assert_equal [nil, "Election of the Speaker"], Yan.activity_votes([s]).first.values_at("q", "t")
  end

  def test_rollcalls_json_is_built_without_running_liquid_in_titles
    v = EscapingTest::VOTE.merge("measure_title" => "A bill {{ site.title }} {% raw %} <b>")
    pages = build_site([EscapingTest::MEMBER], [[v, EscapingTest::DOC]], files: "*.{html,json}")
    rows = JSON.parse(pages.fetch("/activity/rollcalls.json"))["votes"]
    assert_equal ["A bill {{ site.title }} {% raw %} <b>"], rows.map { |r| r["t"] }
    html = pages["/activity/index.html"]
    assert_includes html, 'data-week="2024-12-30"'
    assert_includes html, 'data-kinds="passage:1"'
  end
end

# The home page's modules: closest votes, votes with members against their
# party's majority, this week's roll calls and the top policy areas.
class LiveFloorTest < Minitest::Test
  include SiteBuild

  def status(convened: nil, next_at: nil, pro_forma: nil)
    { "convened_at" => convened, "next_convene_at" => next_at, "next_convene_pro_forma" => pro_forma }
  end

  def test_a_line_per_chamber_from_its_convening_or_its_next
    lines = Yan.live_floor("senate" => status(next_at: "2026-11-16T15:00:00-05:00", pro_forma: false),
                           "house" => status(convened: "2026-11-17T12:00:04-05:00"))
    assert_equal %w[senate house], lines.map { |l| l["chamber"] }
    assert_equal ["Scheduled to convene at 3 p.m. ET", "Convened at noon ET"], lines.map { |l| l["label"] }
    assert_equal [false, true], lines.map { |l| l["in_session"] }
    assert_equal ["2026-11-16T15:00:00-05:00", "2026-11-17T12:00:04-05:00"], lines.map { |l| l["from"] }
    assert_equal ["https://www.senate.gov/floor/", "https://www.youtube.com/USHouseClerk/live"], lines.map { |l| l["watch_url"] }
  end

  # Summer time: the label stays in Eastern wall-clock time.
  def test_the_label_reads_in_eastern_time
    lines = Yan.live_floor("senate" => status(next_at: "2026-07-02T10:30:00-04:00"))
    assert_equal ["Scheduled to convene at 10:30 a.m. ET"], lines.map { |l| l["label"] }
  end

  def test_no_line_for_a_pro_forma_session_no_time_or_no_status
    assert_equal [], Yan.live_floor("senate" => status(next_at: "2026-11-17T10:00:00-05:00", pro_forma: true),
                                    "house" => status)
    assert_equal [], Yan.live_floor(nil)
    assert_equal [], Yan.live_floor("house" => status(convened: "not a time"))
  end

  # The convening wins: a pro forma next session doesn't hide a chamber in session.
  def test_a_convening_shows_even_with_a_pro_forma_next_session
    lines = Yan.live_floor("senate" => status(convened: "2026-11-17T10:00:00-05:00",
                                              next_at: "2026-11-20T11:00:00-05:00", pro_forma: true))
    assert_equal ["Convened at 10 a.m. ET"], lines.map { |l| l["label"] }
    assert_equal [true], lines.map { |l| l["in_session"] }
    assert_equal ["2026-11-17T10:00:00-05:00"], lines.map { |l| l["from"] }
  end

  def build(floor_status)
    schedule = { "items" => [], "floor_status" => floor_status }
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html",
               schedule: schedule).fetch("/index.html")
  end

  # Lines start without .is-live: live-floor.js shows them from their time.
  def test_the_home_page_band_has_a_tab_filtered_line_per_chamber
    html = build("senate" => status(next_at: "2026-11-16T15:00:00-05:00", pro_forma: false),
                 "house" => status(convened: "2026-11-17T12:00:04-05:00"))
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, '<p class="live-line small" data-row data-chamber="senate" data-live-from="2026-11-16T15:00:00-05:00">'
    assert_includes band, '<p class="live-line small" data-row data-chamber="house" data-live-from="2026-11-17T12:00:04-05:00">'
    assert_includes band, "Scheduled to convene at 3 p.m. ET"
    senate, house = band.split('data-chamber="house"')
    assert_includes senate, '<span class="live-flag kicker"><span class="live-dot" aria-hidden="true"></span>Scheduled session</span>'
    refute_includes senate, "In session"
    assert_includes house, '<span class="live-flag kicker"><span class="live-dot pulse" aria-hidden="true"></span>In session</span>'
    refute_includes house, "Scheduled session"
    assert_includes band, '<a class="link" href="https://clerk.house.gov/FloorSummary">Floor summary</a>'
    refute_includes band, "is-live"
    assert_equal 2, band.scan('<a class="link" href="/watch/">All live streams</a>').size
    assert_includes html, '<script src="/assets/js/live-floor.js" defer></script>'
  end

  # A House line from a scheduled time only reads "Scheduled session", like the Senate's.
  def test_a_house_line_from_a_scheduled_time_reads_scheduled_session
    html = build("house" => status(next_at: "2026-11-18T10:00:00-05:00", pro_forma: false))
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, 'data-chamber="house" data-live-from="2026-11-18T10:00:00-05:00"'
    assert_includes band, "Scheduled to convene at 10 a.m. ET"
    assert_includes band, '<span class="live-flag kicker"><span class="live-dot" aria-hidden="true"></span>Scheduled session</span>'
    refute_includes band, "In session"
    refute_includes band, 'data-chamber="senate"'
  end

  def test_no_band_or_script_without_a_line
    html = build("senate" => status, "house" => status)
    refute_includes html, "live-band"
    refute_includes html, "live-floor.js"
  end
end

# The home page's "Last met / Next meets" line per chamber.
class MeetingLinesTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 21, 12, 0, 0, "-05:00")

  def day(date, convened:, adjourned:, pro_forma: nil)
    { "date" => date, "congress" => 119, "convened_at" => convened, "adjourned_at" => adjourned, "pro_forma" => pro_forma }
  end

  def status(convened: nil, next_at: nil, pro_forma: nil)
    { "convened_at" => convened, "next_convene_at" => next_at, "next_convene_pro_forma" => pro_forma }
  end

  # The House is in session: its sitting under way isn't "last met", and it
  # has no next time. The Senate's last and next sittings are pro forma.
  DAYS = {
    "house" => [
      { "date" => "2026-12-16", "congress" => 119, "convened_at" => "2026-12-16T10:00:00-05:00",
        "adjourned_at" => "2026-12-17T00:05:41-05:00", "pro_forma" => nil },
      { "date" => "2026-12-17", "congress" => 119, "convened_at" => "2026-12-17T09:00:00-05:00",
        "adjourned_at" => "2026-12-17T14:23:34-05:00", "pro_forma" => nil },
      { "date" => "2026-12-21", "congress" => 119, "convened_at" => "2026-12-21T09:00:00-05:00",
        "adjourned_at" => nil, "pro_forma" => nil }
    ],
    "senate" => [
      { "date" => "2026-12-21", "congress" => 119, "convened_at" => "2026-12-21T10:00:39-05:00",
        "adjourned_at" => "2026-12-21T10:01:17-05:00", "pro_forma" => true },
      { "date" => "2026-12-19", "congress" => 119, "convened_at" => "2026-12-19T09:00:00-05:00",
        "adjourned_at" => "2026-12-20T04:24:00-05:00", "pro_forma" => false }
    ]
  }.freeze

  STATUS = {
    "house" => { "convened_at" => "2026-12-21T09:00:00-05:00", "next_convene_at" => nil, "next_convene_pro_forma" => nil },
    "senate" => { "convened_at" => nil, "next_convene_at" => "2026-12-24T07:00:00-05:00", "next_convene_pro_forma" => true }
  }.freeze

  def test_last_adjourned_sitting_and_next_convening_per_chamber
    lines = Yan.meeting_lines(DAYS, STATUS, NOW)
    assert_equal %w[senate house], lines.map { |l| l["chamber"] }
    senate, house = lines
    assert_equal "Monday, Dec. 21, 2026 (pro forma)", senate["last"]
    assert_equal "Thursday, Dec. 24, 2026, at 7 a.m. ET (pro forma session)", senate["next"]
    assert_equal "Thursday, Dec. 17, 2026", house["last"]
    assert_nil house["next"]
  end

  def test_a_next_time_already_past_is_left_out
    lines = Yan.meeting_lines({}, { "house" => status(next_at: "2026-12-21T11:00:00-05:00") }, NOW)
    assert_equal [], lines
    lines = Yan.meeting_lines({}, { "house" => status(next_at: "2026-12-22T10:00:00-05:00", pro_forma: false) }, NOW)
    assert_equal [["house", nil, "Tuesday, Dec. 22, 2026, at 10 a.m. ET"]], lines.map { |l| l.values_at("chamber", "last", "next") }
  end

  # A time exactly at the build is still upcoming.
  def test_a_next_time_at_the_build_time_is_kept
    lines = Yan.meeting_lines(nil, { "house" => status(next_at: "2026-12-21T12:00:00-05:00") }, NOW)
    assert_equal ["Monday, Dec. 21, 2026, at noon ET"], lines.map { |l| l["next"] }
  end

  # Two sittings on one legislative day: the later convening wins. With no
  # floor status, the line has only "Last met".
  def test_same_day_sittings_and_a_last_only_line
    days = { "house" => [day("2025-01-03", convened: "2025-01-03T15:00:00-05:00", adjourned: "2025-01-03T18:00:00-05:00",
                             pro_forma: true),
                         day("2025-01-03", convened: "2025-01-03T12:00:00-05:00", adjourned: "2025-01-03T14:00:00-05:00")] }
    lines = Yan.meeting_lines(days, nil, NOW)
    assert_equal [["house", "Friday, Jan. 3, 2025 (pro forma)", nil]], lines.map { |l| l.values_at("chamber", "last", "next") }
  end

  # Summer time: the next time reads in Eastern wall-clock time.
  def test_next_time_reads_in_eastern_time
    lines = Yan.meeting_lines(nil, { "senate" => status(next_at: "2027-07-02T10:30:00-04:00") }, NOW)
    assert_equal "Friday, July 2, 2027, at 10:30 a.m. ET", lines.first["next"]
  end

  def test_no_line_without_data_or_with_bad_data
    assert_equal [], Yan.meeting_lines(nil, nil, NOW)
    assert_equal [], Yan.meeting_lines({ "house" => [day("2026-12-21", convened: nil, adjourned: nil)] }, nil, NOW)
    assert_equal [], Yan.meeting_lines({ "house" => [day("not a date", convened: nil, adjourned: "x")] }, nil, NOW)
  end

  def build(days, floor_status)
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html",
               schedule: { "items" => [], "floor_status" => floor_status }, session_days: days,
               time: "2026-12-21 12:00:00 -0500").fetch("/index.html")
  end

  def test_the_home_page_shows_a_tab_filtered_line_per_chamber
    html = build(DAYS, STATUS)
    band = html[%r{<section class="meet-band".*?</section>}m]
    senate, house = band.split('data-chamber="house"')
    assert_includes senate, '<p class="meet-line small nums" data-row data-chamber="senate">'
    assert_includes senate, "<span>Last met Monday, Dec. 21, 2026 (pro forma)</span>"
    assert_includes senate, "<span>Next meets Thursday, Dec. 24, 2026, at 7 a.m. ET (pro forma session)</span>"
    assert_includes house, "<span>Last met Thursday, Dec. 17, 2026</span>"
    refute_includes house, "Next meets"
  end

  def test_no_band_without_session_days_or_a_next_time
    html = build(nil, { "house" => status, "senate" => status })
    refute_includes html, "meet-band"
  end
end

# /watch/: every official live stream, linked out.
class WatchPageTest < Minitest::Test
  include SiteBuild

  def hearing(id, chamber, time, **rest)
    { "meeting_id" => id, "chamber" => chamber, "congress" => 119, "meeting_time_et" => time,
      "meeting_date" => time[0, 10], "meeting_type" => "Hearing", "meeting_status" => "scheduled",
      "title" => "Hearing #{id}", "building" => nil, "room" => nil, "url" => "https://www.congress.gov/event/#{id}",
      "committees" => [], "witnesses" => [] }.merge(rest.transform_keys(&:to_s))
  end

  def build(hearings: nil, status: MeetingLinesTest::STATUS, days: MeetingLinesTest::DAYS)
    build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "watch/index.html",
               schedule: { "items" => [], "floor_status" => status },
               session_days: days, hearings: hearings,
               time: "2026-12-21 12:00:00 -0500").fetch("/watch/index.html")
  end

  # No floor status or session days yet: the links still show, with no sittings or band.
  def test_the_floor_without_session_data
    html = build(status: nil, days: nil)
    floor = section(html, "floor")
    assert_includes floor, 'href="https://www.senate.gov/floor/"'
    refute_includes floor, "meet-line"
    refute_includes html, "live-band"
  end

  def test_a_canceled_hearing_today_is_listed_and_labeled
    html = build(hearings: [hearing("h-1", "house", "2026-12-21T10:00:00", meeting_status: "canceled")])
    committees = section(html, "committees")
    assert_includes committees, "Hearing h-1"
    assert_includes committees, "· Canceled"
    assert_includes committees, "Canceled ones are labeled."
  end

  def section(html, id) = html[%r{<section id="#{id}".*?</section>}m]

  def test_the_floor_links_each_chambers_official_pages_and_its_sittings
    html = build
    floor = section(html, "floor")
    %w[https://www.senate.gov/floor/ https://www.senate.gov/legislative/floor_activity_pail.htm
       https://www.youtube.com/USHouseClerk/live https://live.house.gov/
       https://clerk.house.gov/FloorSummary].each do |url|
      assert_includes floor, %(href="#{url}"), url
    end
    senate, house = floor.split('<h3 class="kicker">House</h3>')
    assert_includes senate, "<span>Next meets Thursday, Dec. 24, 2026, at 7 a.m. ET (pro forma session)</span>"
    assert_includes house, "<span>Last met Thursday, Dec. 17, 2026</span>"
    # The House is in session: the band shows it, without a link back to this page.
    band = html[%r{<section class="live-band".*?</section>}m]
    assert_includes band, 'data-chamber="house" data-live-from="2026-12-21T09:00:00-05:00"'
    refute_includes band, "/watch/"
  end

  def test_todays_hearings_only_with_video_links
    html = build(hearings: [hearing("h-1", "house", "2026-12-21T10:00:00", video_url: "https://www.youtube.com/watch?v=abc"),
                            hearing("s-2", "senate", "2026-12-21T14:30:00"),
                            hearing("h-3", "house", "2026-12-22T10:00:00")])
    committees = section(html, "committees")
    assert_includes committees, "Hearing h-1"
    assert_includes committees, "Hearing s-2"
    refute_includes committees, "Hearing h-3"
    assert_equal 1, committees.scan(">Video</a>").size
    assert_includes committees, "Monday, Dec. 21, 2026"
  end

  def test_no_hearings_today_says_so
    html = build(hearings: [hearing("h-3", "house", "2026-12-22T10:00:00")])
    committees = section(html, "committees")
    assert_includes committees, "No open committee hearings or markups are listed on Congress.gov for Monday, Dec. 21, 2026."
    refute_includes committees, "Hearing h-3"
    assert_includes committees, 'href="/schedule/#committees"'
    assert_includes section(build, "committees"), "No open committee hearings"
  end

  def test_the_capitol_camera_links_the_senates_page
    assert_includes section(build, "capitol"), 'href="https://www.senate.gov/general/capcam.htm"'
  end
end

class HomeModulesTest < Minitest::Test
  include SiteBuild
  include HouseItem

  def vote(id, chamber, date, yea, nay, needed, share: "1/2", posts: true, against: 0)
    { "vote_id" => id, "chamber" => chamber, "vote_date" => date, "yea_count" => yea, "nay_count" => nay,
      "yeas_needed" => needed, "required_share" => share, "bot_posts" => posts,
      "against_party_majority_count" => against }
  end

  def test_closest_votes_sort_by_how_far_the_yeas_fell_from_the_yeas_needed
    rows = Yan.closest_votes([
      vote("h3", "house", "2026-11-12", 215, 209, 213),               # 2 over
      vote("s2", "senate", "2026-11-12", 58, 40, 60, share: "3/5"),   # 2 short
      vote("h2", "house", "2026-11-11", 300, 140, 294, share: "2/3"), # 6 over
      vote("h1", "house", "2026-11-10", 211, 210, 211),               # exactly enough
      vote("s1", "senate", "2026-10-13", 50, 49, 50),                 # outside the 30 days
      vote("q1", "house", "2026-11-12", 0, 0, nil)                    # a quorum call
    ], { "h1" => { "words" => { "yes" => "Aye", "no" => "No" } } }, 2)
    assert_equal "2026-10-14", rows["since"]
    assert_equal "2026-11-12", rows["through"]
    assert_equal "Oct. 14 through Nov. 12, 2026", rows["range"]
    # Two per chamber, nearest first; ties go to the newest.
    assert_equal %w[h1 h3 s2], rows["rows"].map { |r| r["vote"]["vote_id"] }
    # Each vote's own words; Yea and Nay when its page has none.
    assert_equal %w[Aye Yea], rows["rows"].first(2).map { |r| r["words"]["yes"] }
    s2 = rows["rows"].last
    assert_equal "three-fifths of senators", s2["share"]
    assert_equal 59.2, s2["yea_pct"]
    assert_equal 61.2, s2["tick_pct"]
    refute s2.key?("gap")
  end

  def test_a_tie_the_vice_president_broke_sorts_first_and_the_range_keeps_both_years
    rows = Yan.closest_votes([
      vote("s2", "senate", "2026-01-05", 60, 39, 50),
      vote("s1", "senate", "2026-01-02", 50, 50, 51).merge("tie_breaker_by" => "Vice President"),
      vote("s0", "senate", "2025-12-10", 52, 47, 50)
    ])
    assert_equal %w[s1 s0 s2], rows["rows"].map { |r| r["vote"]["vote_id"] }
    assert_equal "Dec. 7, 2025 through Jan. 5, 2026", rows["range"]
  end

  def test_tick_stays_on_the_bar_when_more_yeas_are_needed_than_were_cast
    row = Yan.closest_votes([vote("s1", "senate", "2026-11-12", 40, 10, 60, share: "3/5")])["rows"].first
    assert_equal 100, row["tick_pct"]
  end

  def test_against_lists_posted_votes_with_names_up_to_five
    views = { "h2" => { "against" => [{ "name" => "A" }] }, "h1" => { "against" => Array.new(6) { { "name" => "B" } } } }
    rows = Yan.against_votes([
      vote("h3", "house", "2026-11-12", 1, 0, 1, posts: false, against: 4), # a rule: not posted
      vote("h2", "house", "2026-11-11", 1, 0, 1, against: 1),
      vote("h1", "house", "2026-11-10", 1, 0, 1, against: 6),
      vote("h0", "house", "2026-11-09", 1, 0, 1, against: 0)
    ], views)
    assert_equal %w[h2 h1], rows.map { |r| r["vote"]["vote_id"] }
    assert_equal [{ "name" => "A" }], rows[0]["names"]
    assert_empty rows[1]["names"]
    assert_equal 6, rows[1]["count"]
  end

  def test_modules_are_nil_until_the_export_carries_their_fields
    old = { "vote_id" => "h1", "chamber" => "house", "vote_date" => "2026-11-12" }
    assert_nil Yan.closest_votes([old])
    assert_nil Yan.against_votes([old], {})
    assert_nil Yan.home_week(nil)
    assert_nil Yan.home_week({ "chambers" => [], "last_week" => "2026-11-09" })
  end

  def test_week_shows_the_newest_week_and_bars_on_one_scale
    dates = { "house" => %w[2026-11-10 2026-11-11], "senate" => %w[2026-11-12 2026-10-27 2026-10-28 2026-10-29] }
    vol = Yan.vote_volume(dates.flat_map { |c, ds| ds.map { |d| { "chamber" => c, "vote_date" => d } } })
    week = Yan.home_week(vol, 2)
    assert_equal "2026-11-09", week["start"]
    assert_equal "2026-11-02", week["first"]
    house, senate = week["chambers"]
    assert_equal [2, 1], [house["total"], senate["total"]]
    assert_equal [0.0, 100.0], house["bars"].map { |b| b["pct"] }
    assert_equal [0.0, 50.0], senate["bars"].map { |b| b["pct"] }
    assert_equal "Senate roll calls per week, week of Nov. 2, 2026 to week of Nov. 9, 2026: 0, 1", senate["label"]
  end

  def test_home_page_renders_the_closest_votes_lines_and_hides_rows_past_the_limit
    member = EscapingTest::MEMBER.merge("official_full_name" => "Jane Doe")
    doc = { "positions" => { "Z000001" => "Aye" }, "party_totals" => { "R" => { "yes" => 1 } },
            "caucus_majority_position" => { "R" => "yes" }, "against_party_majority" => [], "summary" => nil }
    base = { "congress" => 119, "session" => 2, "question" => "On Passage", "result" => "Passed",
             "measure_title" => "A bill", "bot_posts" => false, "against_party_majority_count" => 0 }
    votes = (1..4).map do |roll|
      v = vote("h119-2-#{format("%04d", roll)}", "house", "2026-11-1#{roll}", 1, roll - 1, 1)
      [base.merge(v).merge("roll_number" => roll), doc]
    end
    tie = vote("s119-2-0001", "senate", "2026-11-10", 50, 50, 51)
          .merge(base).merge("roll_number" => 1, "tie_breaker_by" => "Vice President of the United States")
    html = build_site([member], votes + [[tie, doc]]).fetch("/index.html")
    closest = html[%r{<section aria-labelledby="close-h".*?</section>}m]
    assert_includes closest, "Roll calls from Oct. 16 through Nov. 14, 2026"
    assert_includes closest, "1 Aye, 0 No · 1 needed, a majority of those voting"
    assert_includes closest, "50 Aye, 50 No · Tie broken by the Vice President of the United States"
    refute_includes closest, "51 needed"
    # No tick on a tie-break: the needed count leaves out the tie-breaking vote.
    assert_equal 3, closest.scan('class="tick"').size
    # Three per chamber, three shown before the tabs run: the fourth row starts hidden.
    assert_equal 4, closest.scan('<li class="close-item"').size
    assert_equal 1, closest.scan(/<li class="close-item"[^>]* hidden>/).size
  end

  # A chamber tab hides a module with no rows for that chamber, so each module
  # lists the chambers it has rows for; without JS, Coming up shows three per
  # chamber, as the tabs do.
  def test_modules_list_their_chambers_and_coming_up_starts_rows_past_three_hidden
    member = EscapingTest::MEMBER.merge("official_full_name" => "Jane Doe")
    doc = { "positions" => { "Z000001" => "Nay" }, "party_totals" => { "R" => { "no" => 1 } },
            "caucus_majority_position" => { "R" => "yes" },
            "against_party_majority" => [{ "bioguide_id" => "Z000001", "position" => "Nay" }], "summary" => nil }
    v = vote("h119-2-0001", "house", "2026-11-12", 0, 1, 1, against: 1)
        .merge("congress" => 119, "session" => 2, "roll_number" => 1, "question" => "On Passage", "result" => "Failed")
    # A Senate vote with no member against their party: in Closest votes only.
    s = vote("s119-2-0001", "senate", "2026-11-11", 50, 49, 50)
        .merge("congress" => 119, "session" => 2, "roll_number" => 1, "question" => "On Passage", "result" => "Passed")
    senate = (1..4).map do |i|
      { "chamber" => "senate", "item_id" => "s#{i}", "filed_date" => "2026-11-12", "question" => "On the Cloture Motion",
        "measure_label" => "PN#{i}", "title" => "Nomination #{i}", "vote_id" => nil }
    end
    house_item = house("h1", "H.R. 1", "A House bill")
    built = ->(items) do
      build_site([member], [[v, doc], [s, doc.merge("against_party_majority" => [])]], time: "2026-11-13 12:00:00 -0500",
                 schedule: { "items" => items, "senate_next_convene_et" => "2026-11-16T15:00:00" }).fetch("/index.html")
    end
    chambers = ->(page, id) { page[/<section aria-labelledby="#{id}" data-row data-chamber="([^"]*)">/, 1] }
    html = built.call(senate + [house_item])
    # The tabs split the value on spaces: exactly one between chambers.
    assert_equal "senate house", chambers.call(html, "soon-h")
    assert_equal "senate", chambers.call(built.call(senate), "soon-h")
    assert_equal "house", chambers.call(built.call([house_item]), "soon-h")
    assert_equal %w[house senate], chambers.call(html, "close-h").split(" ").sort
    assert_equal "house", chambers.call(html, "against-h")
    soon = html[%r{<section aria-labelledby="soon-h".*?</section>}m]
    assert_equal 5, soon.scan('<li class="vote-item"').size
    assert_equal ["Nomination 4"], soon.scan(%r{<li class="vote-item"[^>]* hidden>.*?<span class="t">(.*?)</span>}m).flatten
    # The lead takes two-thirds only beside the week's column.
    assert_includes html, '<div class="front has-side">'
    assert_includes html, '<aside class="side"'
  end

  # A build with votes always has a week, so the plugin's is replaced with none.
  def test_lead_has_no_side_column_without_a_week
    real = Yan.method(:home_week)
    Yan.define_singleton_method(:home_week) { |*| nil }
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/index.html")
    assert_includes html, '<div class="front">'
    assert_includes html, '<article class="lead">'
    refute_includes html, "has-side"
    refute_includes html, '<aside class="side"'
  ensure
    Yan.define_singleton_method(:home_week, real)
  end

  # The member's seat code comes from member data: escaped in the
  # against-majority list.
  def test_against_names_escape_the_seat_code
    member = EscapingTest::MEMBER.merge("official_full_name" => "Jane Doe", "state" => %q("<x>&'))
    html = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/index.html")
    against = html[%r{<section aria-labelledby="against-h".*?</section>}m]
    assert_includes against, "(R-&quot;&lt;x&gt;&amp;&#39;-4)"
    refute_includes against, "<x>"
  end
end

# House ads (the maker's other projects) go on explainer pages only, never on
# vote, member, bill or other data pages; /about has a credit card instead.
class HouseAdTest < Minitest::Test
  include SiteBuild

  EXPLAINERS = ["/how/bills/index.html", "/how/dictionary/index.html", "/how/expulsion/index.html",
                "/how/house-and-senate/index.html", "/how/missed-votes/index.html",
                "/how/opening-prayers/index.html", "/how/voting/index.html",
                "/how/when-congress-meets/index.html", "/how/amendments-between-chambers/index.html",
                "/how/caucuses/index.html", "/how/leaders/index.html", "/how/vetoes/index.html", "/how/censure/index.html"].freeze

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def links(html)
    html.scan(/<a [^>]*>/)
  end

  def test_explainer_pages_end_main_with_one_slot_of_both_units_the_first_shown
    EXPLAINERS.each do |path|
      html = pages.fetch(path)
      assert_equal 1, html.scan('<aside class="house-ad-slot"').size, path
      assert_includes html, '<link rel="stylesheet" href="/assets/css/house-ads.css">', path
      slot = html[%r{<aside class="house-ad-slot".*?</aside>}m]
      assert html.index(slot) < html.index("</main>"), "#{path}: the slot sits inside <main>"
      assert_match(%r{</aside>\s*</main>}, html, "#{path}: the slot ends <main>")
      assert_includes slot, "data-pagefind-ignore"
      assert_includes slot, "From the maker of Yeas &amp; Nays"
      assert_equal ['<div data-house-ad="keepscore">', '<div data-house-ad="hiringradar" hidden>'],
                   slot.scan(/<div data-house-ad="[^"]*"[^>]*>/)
      assert_includes slot, "Math.random()"
      refute_includes slot, "<script src", "no third-party or external script"
      slot.scan(/<img [^>]*>/).each { |img| assert_includes img, 'loading="lazy"', img }
    end
  end

  def test_each_unit_is_one_tracked_link
    slot = pages.fetch("/how/bills/index.html")[%r{<aside class="house-ad-slot".*?</aside>}m]
    units = slot.split(/<div data-house-ad=/).drop(1)
    assert_equal 2, units.size
    { "keepscore" => "https://keepscorebaseball.com/scorebooks?", "hiringradar" => "https://hiringradarjobs.com/?" }
      .zip(units).each do |(unit, href), html|
        a = links(html)
        assert_equal 1, a.size, unit
        assert_includes a.first, %(href="#{href}utm_source=yeasandnays&amp;utm_medium=house-ad&amp;utm_content=how-bills")
        assert_includes a.first, 'data-umami-event="house-ad-click"'
        assert_includes a.first, %(data-umami-event-unit="#{unit}")
        assert_includes a.first, 'target="_blank" rel="noopener"'
        assert_match(/aria-label="[^"]+"/, a.first)
      end
  end

  def test_no_other_page_has_a_house_ad
    assert_includes pages.keys, "/votes/119/house/1/1/index.html"
    assert pages.keys.any? { |p| p.start_with?("/members/") && p != "/members/index.html" }, "a member page"
    (pages.keys - EXPLAINERS).each do |path|
      refute_includes pages[path], "house-ad-slot", path
      refute_includes pages[path], "house-ads.css", path
    end
  end

  # Only the default layout includes the slot, and only explainer pages opt in.
  def test_only_explainer_sources_opt_in
    sources = Dir[File.join(SOURCE, "{_layouts,_includes,**}", "*.html")].reject { |f| f.match?(%r{/(_site|vendor|node_modules)/}) }
    including = sources.select { |f| File.read(f).include?("house-ad.html") }.map { |f| f.delete_prefix(SOURCE) }
    assert_equal ["/_layouts/default.html"], including.uniq
    opted_in = sources.select { |f| File.read(f) =~ /\A---\n(?:.*\n)*?house_ad: true\n/ }.map { |f| f.delete_prefix(SOURCE) }
    assert_equal EXPLAINERS.sort, opted_in.uniq.sort
  end

  def test_about_has_three_credit_rows_and_no_rotating_ad
    about = pages.fetch("/about/index.html")
    refute_includes about, "house-ad-slot"
    refute_includes about, "data-house-ad"
    card = about[%r{<div class="credit">.*?</ul>\s*</div>}m]
    rows = links(card)
    assert_equal 3, rows.size
    %w[rachelsprague.com keepscorebaseball.com hiringradarjobs.com].zip(rows).each do |host, a|
      assert_includes a, %(href="https://#{host}/?utm_source=yeasandnays&amp;utm_medium=house-ad&amp;utm_content=about")
      assert_includes a, 'data-umami-event="house-ad-click"'
    end
    assert_equal ["rachelsprague.com", "KeepScore", "HiringRadar"], card.scan(%r{<span class="credit-name">([^<]*)</span>}).flatten
  end
end

class MemberChartsTest < Minitest::Test
  include SiteBuild

  def bill(area, n = 1) = { "bill_id" => "119-hr-#{n}", "measure_label" => "H.R. #{n}", "title" => "Bill #{n}", "policy_area" => area }

  def test_areas_sort_most_first_with_unassigned_last
    bills = [bill("Health"), bill("Taxation"), bill(nil), bill("Health"), bill(""), bill("Agriculture and Food")]
    areas = Yan.member_areas(bills)
    assert_equal ["Health", "Agriculture and Food", "Taxation", "Not yet assigned"], areas["shown"].map { |a| a["area"] }
    assert_equal [2, 1, 1, 2], areas["shown"].map { |a| a["count"] }
    assert_equal [100.0, 50.0, 50.0, 100.0], areas["shown"].map { |a| a["pct"] }
    assert_empty areas["more"]
    # Each bill carries its row's filter value.
    assert_equal %w[health taxation not-yet-assigned health not-yet-assigned agriculture-and-food], bills.map { |b| b["area_slug"] }
    assert_nil Yan.member_areas([])
    assert_nil Yan.member_areas(nil)
  end

  def test_areas_fold_only_when_more_than_two_are_left
    ten = (1..10).map { |i| bill("Area #{format("%02d", i)}") }
    assert_equal [10, 0], Yan.member_areas(ten, 8).values_at("shown", "more").map(&:size)
    eleven = ten + [bill("Area 11")]
    assert_equal [8, 3], Yan.member_areas(eleven, 8).values_at("shown", "more").map(&:size)
  end

  def vote_area(area, kind = "policy_area", n = 1) = { "area" => area, "area_kind" => kind, "roll_calls" => n }

  def test_vote_areas_take_the_congress_asked_for_link_each_row_and_put_unassigned_last
    groups = [
      { "congress" => 120, "areas" => [vote_area("Health")] },
      { "congress" => 119, "areas" => [
        vote_area("Not yet assigned by CRS", "unassigned", 9), vote_area("Rules for floor debate", "rules", 8),
        vote_area("Health", "policy_area", 5), vote_area("Nominations", "nominations", 4),
        vote_area("Taxation", "policy_area", 2)
      ] }
    ]
    areas = Yan.member_vote_areas(groups, 119, %w[health])
    assert_equal ["Rules for floor debate", "Health", "Nominations", "Taxation", "Not yet assigned by CRS"],
                 areas["shown"].map { |a| a["area"] }
    # Taxation has no page here, and the unassigned row has nowhere to go.
    assert_equal ["/how/dictionary/#rule", "/policy-areas/health/", "/how/dictionary/#nomination", nil, nil],
                 areas["shown"].map { |a| a["url"] }
    assert_empty areas["more"]
    assert areas["has_rules"]
    assert areas["has_nominations"]
    refute Yan.member_vote_areas(groups, 120, %w[health])["has_rules"]
    assert_nil Yan.member_vote_areas(groups, 118, %w[health])
    assert_nil Yan.member_vote_areas([{ "congress" => 119, "areas" => [] }], 119, [])
    assert_nil Yan.member_vote_areas(nil, 119, [])
  end

  def test_agreement_takes_the_congress_asked_for_names_each_colleague_and_drops_unknown_ones
    counts = { "both_voted" => 8, "same_votes" => 6, "different_votes" => 2, "same_votes_pct" => 75.0 }
    groups = [
      { "congress" => 120, "colleagues" => [counts.merge("bioguide_id" => "C3")] },
      { "congress" => 119, "colleagues" => [counts.merge("bioguide_id" => "C3"), counts.merge("bioguide_id" => "Z9")] }
    ]
    by_id = { "C3" => { "name" => "Sen. C", "party" => "R", "url" => "/members/C3/" } }
    rows = Yan.member_agreement(groups, 119, by_id)
    assert_equal [counts.merge("bioguide_id" => "C3", "name" => "Sen. C", "party" => "R", "url" => "/members/C3/")],
                 rows
    assert_nil Yan.member_agreement(groups, 118, by_id)
    assert_nil Yan.member_agreement([{ "congress" => 119, "colleagues" => [counts.merge("bioguide_id" => "Z9")] }],
                                    119, by_id)
    assert_nil Yan.member_agreement(nil, 119, by_id)
  end

  def test_vote_areas_fold_only_when_more_than_two_are_left
    eleven = [{ "congress" => 119, "areas" => (1..11).map { |i| vote_area("Area #{i}") } }]
    assert_equal [8, 3], Yan.member_vote_areas(eleven, 119, [], 8).values_at("shown", "more").map(&:size)
    ten = [{ "congress" => 119, "areas" => (1..10).map { |i| vote_area("Area #{i}") } }]
    assert_equal [10, 0], Yan.member_vote_areas(ten, 119, [], 8).values_at("shown", "more").map(&:size)
  end

  def test_area_slug
    assert_equal "armed-forces-and-national-security", Yan.area_slug("Armed Forces and National Security")
    assert_equal "a-b-c", Yan.area_slug(%(A & "B" <c>))
  end

  def test_months_span_the_chamber_and_count_cast_and_missed
    votes = [
      { "chamber" => "house", "congress" => 119, "vote_date" => "2025-07-30" },
      { "chamber" => "house", "congress" => 119, "vote_date" => "2025-10-01" },
      { "chamber" => "senate", "congress" => 119, "vote_date" => "2025-09-02" }
    ]
    months = Yan.chamber_months(votes)
    assert_equal %w[2025-07 2025-08 2025-09 2025-10], months[["house", 119]]
    assert_equal %w[2025-09], months[["senate", 119]]

    list = [{ "vote" => votes[0], "position" => "Yea" }, { "vote" => votes[0], "position" => "Not Voting" },
            { "vote" => votes[0], "position" => "Present" }, { "vote" => votes[1], "position" => "Nay" }]
    mo = Yan.member_months(list, months[["house", 119]])
    assert_equal [[2, 1], [0, 0], [0, 0], [1, 0]], mo["months"].map { |r| [r["cast"], r["missed"]] }
    assert_equal [66.7, 33.3], mo["months"].first.values_at("cast_pct", "missed_pct")
    assert_equal ["July 2025", "Oct. 2025"], mo.values_at("first", "last")
    # The first month names its year; the rest show an initial.
    assert_equal [2025, nil, nil, nil], mo["months"].map { |r| r["year"] }
    assert_equal %w[J A S O], mo["months"].map { |r| r["initial"] }
    assert_nil Yan.member_months([], months[["house", 119]])
    assert_nil Yan.member_months(list, nil)
  end

  def test_months_cross_a_new_year_and_label_january
    votes = [{ "chamber" => "senate", "congress" => 119, "vote_date" => "2025-12-18" },
             { "chamber" => "senate", "congress" => 119, "vote_date" => "2026-02-02" }]
    months = Yan.chamber_months(votes)[["senate", 119]]
    assert_equal %w[2025-12 2026-01 2026-02], months
    mo = Yan.member_months(votes.map { |v| { "vote" => v, "position" => "Yea" } }, months)
    assert_equal [2025, 2026, nil], mo["months"].map { |r| r["year"] }
    assert_equal ["Dec. 2025", "Feb. 2026"], mo.values_at("first", "last")
  end

  def test_majority_months_count_yea_or_nay_votes_where_the_caucus_had_a_majority
    votes = [{ "chamber" => "house", "congress" => 119, "vote_date" => "2025-07-30" },
             { "chamber" => "house", "congress" => 119, "vote_date" => "2025-09-10" }]
    months = %w[2025-07 2025-08 2025-09]
    list = [
      { "vote" => votes[0], "position" => "Yea", "against" => false, "majority" => "Yea" },
      { "vote" => votes[0], "position" => "Nay", "against" => false, "majority" => "Nay" },
      { "vote" => votes[0], "position" => "No", "against" => true, "majority" => "Aye" },
      # Not counted: no Yea or Nay, or no caucus majority (a tie).
      { "vote" => votes[0], "position" => "Not Voting", "against" => false, "majority" => "Yea" },
      { "vote" => votes[0], "position" => "Present", "against" => false, "majority" => "Yea" },
      { "vote" => votes[0], "position" => "Yea", "against" => false, "majority" => nil },
      { "vote" => votes[1], "position" => "Guilty", "against" => true, "majority" => "Not Guilty" }
    ]
    mo = Yan.member_majority_months(list, months)
    assert_equal [[2, 1, 3], [0, 0, 0], [0, 1, 1]], mo["months"].map { |r| r.values_at("with", "against", "total") }
    # Each month is shown in full; an empty month is 0 and 0.
    assert_equal [[66.7, 33.3], [0.0, 0.0], [0.0, 100.0]], mo["months"].map { |r| r.values_at("with_pct", "against_pct") }
    assert_equal ["July 2025", "Sept. 2025"], mo.values_at("first", "last")
    assert_equal [2025, nil, nil], mo["months"].map { |r| r["year"] }
    assert_equal %w[J A S], mo["months"].map { |r| r["initial"] }
  end

  def test_majority_months_keep_a_sliver_for_one_vote_against_many
    vote = { "chamber" => "house", "congress" => 119, "vote_date" => "2025-07-30" }
    list = Array.new(2000) { { "vote" => vote, "position" => "Yea", "against" => false, "majority" => "Yea" } }
    list << { "vote" => vote, "position" => "Nay", "against" => true, "majority" => "Yea" }
    row = Yan.member_majority_months(list, %w[2025-07])["months"].first
    assert_equal [99.9, 0.1], row.values_at("with_pct", "against_pct")
  end

  def test_majority_months_nil_without_any_counted_vote
    vote = { "chamber" => "senate", "congress" => 119, "vote_date" => "2025-07-30" }
    only_missed = [{ "vote" => vote, "position" => "Not Voting", "against" => false, "majority" => "Yea" }]
    assert_nil Yan.member_majority_months(only_missed, %w[2025-07])
    assert_nil Yan.member_majority_months([], %w[2025-07])
    assert_nil Yan.member_majority_months([{ "vote" => vote, "position" => "Yea", "majority" => "Yea" }], nil)
  end

  def test_medians_count_only_members_with_roll_calls_in_that_congress
    members = [
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 10, "missed_votes_pct" => 1.0, "with_party_majority_pct" => 90.0 },
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 10, "missed_votes_pct" => 2.0, "with_party_majority_pct" => nil },
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 10, "missed_votes_pct" => 5.5, "with_party_majority_pct" => 95.0 },
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => 0, "missed_votes_pct" => 0.0 },
      { "chamber" => "house", "last_congress" => 118, "roll_calls" => 10, "missed_votes_pct" => 50.0 }
    ]
    m = Yan.chamber_medians(members, 119)
    assert_equal({ "name" => "House", "members" => 3, "missed_votes_pct" => 2.0, "with_party_majority_pct" => 92.5 }, m["house"])
    assert_nil m["senate"]["missed_votes_pct"]
  end

  def test_medians_leave_out_members_under_a_tenth_of_the_chambers_most_roll_calls
    house = [[95, 1.0], [10, 3.0], [9, 80.0]].map do |n, pct|
      { "chamber" => "house", "last_congress" => 119, "roll_calls" => n, "missed_votes_pct" => pct, "with_party_majority_pct" => 100.0 - pct }
    end
    # The minimum is per chamber, and the most is from this Congress only.
    senate = [{ "chamber" => "senate", "last_congress" => 119, "roll_calls" => 1, "missed_votes_pct" => 4.0 },
              { "chamber" => "senate", "last_congress" => 118, "roll_calls" => 900, "missed_votes_pct" => 50.0 }]
    m = Yan.chamber_medians(house + senate, 119)
    assert_equal({ "name" => "House", "members" => 2, "missed_votes_pct" => 2.0, "with_party_majority_pct" => 98.0 }, m["house"])
    assert_equal 1, m["senate"]["members"]
    # Exactly a tenth counts.
    house.first["roll_calls"] = 100
    assert_equal 2, Yan.chamber_medians(house, 119)["house"]["members"]
  end

  # A returning member on 120th roll calls before congress-legislators lists their new term.
  def test_medians_count_a_member_with_roll_calls_but_no_term_dates
    members = [
      { "chamber" => "house", "last_congress" => 120, "served_in_congress" => true, "roll_calls" => 4, "missed_votes_pct" => 0.0 },
      { "chamber" => "house", "last_congress" => 120, "served_in_congress" => false, "served_from" => nil,
        "roll_calls" => 4, "missed_votes_pct" => 50.0 }
    ]
    m = Yan.chamber_medians(members, 120)
    assert_equal 2, m["house"]["members"]
    assert_equal 25.0, m["house"]["missed_votes_pct"]
  end

  def report_card_member(id, roll_calls, missed, bills, chamber: "house", congress: 119, cross: nil)
    { "bioguide_id" => id, "chamber" => chamber, "last_congress" => congress, "roll_calls" => roll_calls,
      "missed_votes_pct" => missed, "with_party_majority_pct" => 90.0, "bills_sponsored" => bills,
      "cross_party_cosponsors_pct" => cross }
  end

  def report_card_cell(cards, chamber, id, key)
    row = cards[chamber]["rows"].find { |r| r["member"]["bioguide_id"] == id }
    row["cells"][Yan::REPORT_CARD_MEASURES.index { |m| m["key"] == key }]
  end

  def test_report_cards_rank_highest_first_and_share_ties
    members = [
      report_card_member("A", 100, 2.0, 5, cross: 10.0),
      report_card_member("B", 100, 7.5, 5),
      report_card_member("C", 100, 1.0, 9, cross: 30.0),
      report_card_member("D", 100, 2.0, 0, cross: 10.0)
    ]
    cards = Yan.report_cards(members, 119)
    assert_equal({ "value" => 7.5, "rank" => 1, "tied" => false }, report_card_cell(cards, "house", "B", "missed_votes_pct"))
    assert_equal({ "value" => 2.0, "rank" => 2, "tied" => true }, report_card_cell(cards, "house", "A", "missed_votes_pct"))
    assert_equal({ "value" => 2.0, "rank" => 2, "tied" => true }, report_card_cell(cards, "house", "D", "missed_votes_pct"))
    assert_equal 4, report_card_cell(cards, "house", "C", "missed_votes_pct")["rank"]
    # After two members tied for 2nd, the next is 4th; a zero is ranked like any count.
    assert_equal 1, report_card_cell(cards, "house", "C", "bills_sponsored")["rank"]
    assert_equal 4, report_card_cell(cards, "house", "D", "bills_sponsored")["rank"]
    # No value (no cosponsors): listed with no rank, and not counted in out_of.
    assert_equal({ "value" => nil }, report_card_cell(cards, "house", "B", "cross_party_cosponsors_pct"))
    assert_equal 3, cards["house"]["out_of"][Yan::REPORT_CARD_MEASURES.index { |m| m["key"] == "cross_party_cosponsors_pct" }]
    assert_equal 4, cards["house"]["out_of"].first
    assert_equal 0, cards["house"]["unranked"]
    assert_empty cards["senate"]["rows"]
  end

  def test_report_cards_list_members_under_the_minimum_without_ranking_them
    members = [
      report_card_member("A", 100, 2.0, 5),
      report_card_member("B", 100, 1.0, 3),
      # Under a tenth of the most roll calls: listed, not ranked, and not counted.
      report_card_member("N", 9, 50.0, 1),
      # No roll calls, or a different Congress: not listed.
      report_card_member("Z", 0, 0.0, 0),
      report_card_member("O", 100, 3.0, 2, congress: 118),
      report_card_member("S", 50, 4.0, 2, chamber: "senate")
    ]
    cards = Yan.report_cards(members, 119)
    assert_equal %w[A B N], cards["house"]["rows"].map { |r| r["member"]["bioguide_id"] }
    n = cards["house"]["rows"].last
    refute n["ranked"]
    assert_equal({ "value" => 50.0 }, n["cells"].first)
    assert_equal 1, report_card_cell(cards, "house", "A", "missed_votes_pct")["rank"]
    assert_equal 2, cards["house"]["out_of"].first
    assert_equal 1, cards["house"]["unranked"]
    assert_equal 1, report_card_cell(cards, "senate", "S", "missed_votes_pct")["rank"]
  end

  def test_report_cards_page_shows_counts_ranks_and_blanks
    stats = { "roll_calls" => 10, "votes_cast" => 9, "missed_votes" => 1, "missed_votes_pct" => 10.0,
              "party_majority_votes" => 9, "with_party_majority_pct" => 88.9 }
    jane = EscapingTest::MEMBER.merge(stats, "member_label" => %q(Doe "JJ" (R-AL-4)), "bills_sponsored" => 3,
                                      "bills_past_committee" => 1, "bills_passed_one_chamber" => 1,
                                      "bills_became_law" => 0, "cross_party_cosponsors_pct" => nil)
    # Left office; no sponsored list fetched yet.
    ann = EscapingTest::MEMBER.merge(stats, "bioguide_id" => "Z000002", "last_name" => "Ames", "member_label" => "Ames (R-AL-5)",
                                     "missed_votes_pct" => 0.0, "is_current" => false, "served_to" => "2025-06-30")
    html = build_site([jane, ann], [[EscapingTest::VOTE, EscapingTest::DOC]], files: "index.html")["/members/report-cards/index.html"]
    rows = html.scan(%r{<tr data-row.*?</tr>}m)
    assert_equal 2, rows.size
    ames, doe = rows
    assert_includes doe, "Doe &quot;JJ&quot; (R-AL-4)"
    assert_includes doe, %(10.0%<br><span class="small muted rank">1st of 2</span>)
    assert_includes doe, %(88.9%<br><span class="small muted rank">tied 1st of 2</span>)
    assert_includes doe, %(3<br><span class="small muted rank">1st of 1</span>)
    assert_includes doe, %(0<br><span class="small muted rank">1st of 1</span>)
    assert_includes doe, %(aria-label="Not available")
    assert_includes ames, "Served until June 30, 2025"
    assert_includes ames, %(0.0%<br><span class="small muted rank">2nd of 2</span>)
    assert_equal 5, ames.scan(%(aria-label="Not available")).size
    assert_includes html, "No roll calls yet in the 119th Congress."
  end

  def test_member_report_card_labels_a_row_with_its_ranks
    members = [
      report_card_member("A", 100, 2.0, 5, cross: 10.0),
      report_card_member("B", 100, 7.5, 5),
      report_card_member("N", 9, 50.0, 1)
    ]
    cards = Yan.report_cards(members, 119)
    house = cards["house"]
    a = Yan.member_report_card(house, house["rows"][0])
    assert_equal "House", a["chamber_name"]
    assert a["ranked"]
    assert_equal Yan::REPORT_CARD_MEASURES.size, a["items"].size
    assert_equal({ "label" => "Votes missed", "pct" => true, "value" => 2.0, "rank" => 2, "tied" => false, "out_of" => 2 },
                 a["items"].first)
    assert_equal({ "label" => "Bills introduced", "value" => 5, "rank" => 1, "tied" => true, "out_of" => 2 },
                 a["items"][2])
    # Under the minimum: counts, no ranks.
    n = Yan.member_report_card(house, house["rows"][2])
    refute n["ranked"]
    assert_equal({ "label" => "Votes missed", "pct" => true, "value" => 50.0, "out_of" => 2 }, n["items"].first)
  end

  def test_member_page_shows_report_card_ranks_and_blanks
    stats = { "roll_calls" => 10, "votes_cast" => 9, "missed_votes" => 1, "missed_votes_pct" => 10.0,
              "party_majority_votes" => 9, "with_party_majority_pct" => 88.9 }
    jane = EscapingTest::MEMBER.merge(stats, "bills_sponsored" => 3, "bills_past_committee" => 1,
                                      "bills_passed_one_chamber" => 1, "bills_became_law" => 0,
                                      "cross_party_cosponsors_pct" => nil)
    ann = EscapingTest::MEMBER.merge(stats, "bioguide_id" => "Z000002", "last_name" => "Ames", "missed_votes_pct" => 0.0)
    pages = build_site([jane, ann], [[EscapingTest::VOTE, EscapingTest::DOC]])
    html = pages.fetch("/members/Z000001/index.html")
    card = html[%r{<table class="roll nums report-card">.*?</table>}m]
    assert_includes card, "Rank in the House"
    assert_includes card, %(<th scope="row">Votes missed</th>\n      <td class="r">10.0%</td>\n      <td class="r">1st of 2</td>)
    assert_includes card, %(<td class="r">88.9%</td>\n      <td class="r">tied 1st of 2</td>)
    assert_includes card, %(<td class="r">3</td>\n      <td class="r">1st of 1</td>)
    assert_equal 1, card.scan(%(aria-label="Not available")).size
    assert_includes html, %(href="/members/report-cards/")
    refute_includes html, "Not ranked:"
  end

  def test_member_page_report_card_without_ranks_under_the_minimum
    stats = { "votes_cast" => 9, "missed_votes" => 1, "missed_votes_pct" => 10.0,
              "party_majority_votes" => 9, "with_party_majority_pct" => 88.9, "bills_sponsored" => 2 }
    # Under a tenth of the most roll calls in the chamber (Ames, 100).
    jane = EscapingTest::MEMBER.merge(stats, "roll_calls" => 9)
    ann = EscapingTest::MEMBER.merge(stats, "bioguide_id" => "Z000002", "last_name" => "Ames", "roll_calls" => 100)
    html = build_site([jane, ann], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/members/Z000001/index.html")
    card = html[%r{<table class="roll nums report-card">.*?</table>}m]
    assert_includes card, %(<td class="r">10.0%</td>\n      <td class="r"></td>)
    assert_includes card, %(<td class="r">2</td>\n      <td class="r"></td>)
    refute_match(/\d of \d/, card)
    assert_includes html, "Not ranked: fewer than a tenth as many roll calls as the House member with the most."
  end

  def test_member_page_shows_medians_months_and_area_filters
    member = EscapingTest::MEMBER.merge("roll_calls" => 1, "votes_cast" => 1, "missed_votes" => 0, "missed_votes_pct" => 0.0,
                                        "party_majority_votes" => 1, "with_party_majority_pct" => 0.0)
    bills = [bill(%(Arts & "Culture" <x>), 1), bill(nil, 2)]
    html = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]],
                      member_files: { "Z000001" => { "sponsored" => bills, "cosponsored" => [] } })
               .fetch("/members/Z000001/index.html")
    assert_includes html, %(<span class="med">House median: 0.0%</span>)
    assert_includes html, %(<span class="m-month" title="Jan. 2025: 1 cast, 0 missed">)
    # Plain text until filters.js makes it a button, so it's no dead control without JS.
    assert_includes html, %(<span class="m-area" data-button data-tab="area" data-value="arts-culture-x">)
    refute_includes html, %(<button type="button" data-tab="area" data-value="arts)
    assert_includes html, "<span>Arts &amp; &quot;Culture&quot; &lt;x&gt;</span>"
    assert_includes html, %(<li class="vrow" data-row data-area="arts-culture-x">)
    assert_includes html, %(<li class="vrow" data-row data-area="not-yet-assigned">)
    assert_includes html, %(data-count data-noun="in the 119th Congress")
    # No cosponsored bills: no chart for them.
    assert_equal 1, html.scan('<div class="m-areas">').size
  end
end

# The party-majority basis and month charts on a member page, from vote files to
# the built page: an independent, a mid-Congress caucus change and a chamber switch.
class MemberMajorityTest < Minitest::Test
  include SiteBuild

  STATS = { "roll_calls" => 3, "votes_cast" => 3, "missed_votes" => 0, "missed_votes_pct" => 0.0,
            "party_majority_votes" => 3, "with_party_majority_pct" => 66.7 }.freeze

  def vote(roll, date, chamber = "house")
    EscapingTest::VOTE.merge("vote_id" => "#{chamber[0]}119-1-#{format("%04d", roll)}", "chamber" => chamber,
                             "roll_number" => roll, "vote_date" => date)
  end

  # A vote file where the D majority voted yes and the R majority no. As the
  # export does, "against" follows the caucus the member was in on the date.
  def doc(position, caucus, as_of: nil)
    against = position != { "D" => "Yea", "R" => "Nay" }.fetch(caucus)
    d = EscapingTest::DOC.merge(
      "positions" => { "Z000001" => position }, "caucus_majority_position" => { "D" => "yes", "R" => "no" },
      "against_party_majority" => against ? [{ "bioguide_id" => "Z000001", "position" => position }] : []
    )
    as_of ? d.merge("members_as_of_vote" => { "Z000001" => as_of }) : d
  end

  def page(member, votes)
    build_site([EscapingTest::MEMBER.merge(STATS).merge(member)], votes).fetch("/members/Z000001/index.html")
  end

  # "title" text of each column in the party-majority chart, oldest first.
  def majority_titles(html)
    html.scan(/<span class="m-month" title="([^"]*(?:with,|no such votes)[^"]*)">/).flatten
  end

  def test_an_independent_is_counted_and_named_by_caucus
    html = page({ "party" => "I", "caucus_party" => "D" },
                [[vote(1, "2025-01-03"), doc("Yea", "D")], [vote(2, "2025-03-04"), doc("Nay", "D")]])
    assert_includes html, "Yea or Nay votes where the Democratic caucus had a majority"
    assert_includes html, ">Voted with caucus majority by month</h3>"
    assert_equal ["Jan. 2025: 1 with, 0 against (100.0% with)", "Feb. 2025: no such votes",
                  "March 2025: 0 with, 1 against (0.0% with)"], majority_titles(html)
    assert_match(%r{<th scope="row">Feb. 2025</th><td class="r">0</td><td class="r">0</td><td class="r">0</td><td class="r">—</td>}, html)
    assert_includes html, "D majority voted Yea"
  end

  def test_a_party_member_reads_as_the_party
    html = page({}, [[vote(1, "2025-01-03"), doc("Nay", "R")]])
    assert_includes html, "Yea or Nay votes where the party had a majority"
    assert_includes html, ">Voted with party majority by month</h3>"
  end

  def test_each_vote_counts_by_the_caucus_held_on_its_date
    earlier = { "chamber" => "house", "state" => "AL", "district" => 4, "party" => "R", "caucus_party" => "R" }
    html = page({ "party" => "I", "caucus_party" => "D" },
                [[vote(2, "2025-02-04"), doc("Yea", "D")], [vote(1, "2025-01-03"), doc("Nay", "R", as_of: earlier)]])
    assert_equal ["Jan. 2025: 1 with, 0 against (100.0% with)", "Feb. 2025: 1 with, 0 against (100.0% with)"],
                 majority_titles(html)
    assert_includes html, "R majority voted Nay"
    assert_includes html, "D majority voted Yea"
    # The caucus changed during the Congress, so the tile names neither.
    assert_includes html, "Yea or Nay votes where the caucus they belonged to at the time had a majority"
  end

  # An independent whose only caucus this Congress differs from their current one (the
  # current record changed after their last vote) is named by the caucus on their votes.
  def test_an_independent_is_named_by_the_caucus_on_their_votes
    earlier = { "chamber" => "house", "state" => "AL", "district" => 4, "party" => "I", "caucus_party" => "R" }
    html = page({ "party" => "I", "caucus_party" => "D" }, [[vote(1, "2025-01-03"), doc("Nay", "R", as_of: earlier)]])
    assert_includes html, "Yea or Nay votes where the Republican caucus had a majority"
  end

  def test_month_charts_count_both_chambers_after_a_switch
    html = page({ "chamber" => "senate", "district" => nil },
                [[vote(1, "2025-03-04", "senate"), doc("Nay", "R")], [vote(1, "2025-01-03"), doc("Nay", "R")]])
    assert_equal ["Jan. 2025: 1 with, 0 against (100.0% with)", "Feb. 2025: no such votes",
                  "March 2025: 1 with, 0 against (100.0% with)"], majority_titles(html)
    assert_includes html, %(title="Jan. 2025: 1 cast, 0 missed")
    assert_includes html, %(title="March 2025: 1 cast, 0 missed")
  end
end

# A member page's Activity feed (Yan.member_activity, member_activity.html).
class MemberActivityTest < Minitest::Test
  include SiteBuild

  def pos(date, against: false, id: date)
    { "vote" => { "vote_id" => id, "vote_date" => date }, "position" => "Yea", "against" => against }
  end

  def bill(label, introduced, cosponsored = nil)
    { "measure_label" => label, "introduced_date" => introduced, "cosponsored_date" => cosponsored }
  end

  def rows(week) = week["rows"].map { |r| [r["date"], r["kinds"]] }

  def test_votes_and_bills_by_week_newest_first
    weeks = Yan.member_activity(
      [pos("2026-12-16", id: "b"), pos("2026-12-16", id: "a", against: true), pos("2026-12-08")],
      [bill("H.R. 1", "2026-12-16")],
      [bill("H.R. 2", "2026-11-01", "2026-12-17"), bill("H.R. 3", "2026-12-01")] # no date yet: left out
    )
    assert_equal %w[2026-12-14 2026-12-07], weeks.map { |w| w["week"] }
    assert_equal "Week of Dec. 14, 2026", weeks[0]["label"]
    # Newest day first; on one day votes in record order, then introduced.
    assert_equal [%w[2026-12-17 cosponsored], %w[2026-12-16 vote], ["2026-12-16", "vote against"], %w[2026-12-16 introduced]],
                 rows(weeks[0])
    assert_equal %w[b a], weeks[0]["rows"][1..2].map { |r| r["vote"]["vote_id"] }
    assert_equal "2 votes · 1 introduced · 1 cosponsored", weeks[0]["counts"]
    assert_equal "1 vote", weeks[1]["counts"]
    assert(weeks.all? { |w| w["recent"] })
  end

  # Past the latest ACTIVITY_WEEKS weeks with activity, a week lists only its votes
  # against majority, and a week with none of those is left out.
  def test_older_weeks_keep_only_votes_against_majority
    recent = (0...Yan::ACTIVITY_WEEKS).map { |i| pos((Date.new(2026, 12, 16) - 7 * i).to_s) }
    older = [pos("2026-09-02", against: true), pos("2026-09-01"), pos("2026-08-25")]
    weeks = Yan.member_activity(recent + older, [bill("H.R. 9", "2026-09-03")], [])
    assert_equal Yan::ACTIVITY_WEEKS + 1, weeks.size
    old = weeks.last
    assert_equal ["2026-08-31", false], [old["week"], old["recent"]]
    assert_equal [["2026-09-02", "vote against"]], rows(old)
    assert_equal "1 vote against majority", old["counts"]
  end

  def test_majority_basis_names_the_caucus_on_counted_votes
    ind = { "party" => "I", "caucus_party" => "D" }
    counted = ->(c) { { "caucus" => c, "majority" => "Yea" } }
    assert_equal "the party", Yan.majority_basis({ "party" => "R" }, [counted.("R")])
    assert_equal "the Republican caucus", Yan.majority_basis(ind, [counted.("R"), counted.("R")])
    # A vote where the caucus had no majority doesn't count toward the name.
    assert_equal "the Democratic caucus", Yan.majority_basis(ind, [{ "caucus" => "R", "majority" => nil }])
    assert_equal "the caucus they belonged to at the time", Yan.majority_basis(ind, [counted.("R"), counted.("D")])
    assert_equal "the party", Yan.majority_basis({ "party" => "I", "caucus_party" => nil }, [])
  end

  def test_no_activity_lists_no_weeks
    assert_equal [], Yan.member_activity([], [], [bill("H.R. 2", "2026-11-01")])
  end

  def test_page_lists_the_feed_above_the_bill_lists
    b = MemberCosponsoredTest::BILL.merge("cosponsored_date" => "2025-01-03")
    html = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                      member_files: { "Z000001" => { "sponsored" => [], "cosponsored" => [b] } })
           .fetch("/members/Z000001/index.html")
    section = html[%r{<section aria-labelledby="activity-h".*?</section>}m]
    assert_operator html.index('aria-labelledby="activity-h"'), :<, html.index('aria-labelledby="cosponsored-h"')
    assert_includes section, %(<h3 class="act-week-h nums"><span>Week of Dec. 30, 2024</span> <span class="muted" data-week-counts>1 vote · 1 cosponsored</span></h3>)
    # The fixture's member voted against their party's majority.
    assert_includes section, %(<li data-act data-kind="vote against">)
    assert_includes section, %(<li data-act data-kind="cosponsored">)
    assert_includes section, "Jan. 3, 2025 · Cosponsored"
    assert_includes section, %(<a class="t headline-link" href="#{b["congress_gov_url"]}">A bill to rename a post office</a>)
    assert_includes section, "Cosponsorship dates are from GovInfo"
    assert_includes html, %(<script src="/assets/js/member-activity.js" defer></script>)
  end
end

# The service line and Congressional Directory biography on member pages.
class MemberBioTest < Minitest::Test
  include SiteBuild

  BIO = {
    "edition" => "CDIR-2026-02-20", "date_issued" => "2026-02-20",
    "opening" => %q(of "Oak" <town>, CA; born in O'Fallon & Co, MO, May 1, 1970),
    "education" => "B.A., Example College, 1992", "professional_history" => "teacher, 1992-2000",
    "military_service" => nil
  }.freeze

  def service(fields) = Yan.service_line({ "chamber" => "house", "is_current" => true,
                                           "chamber_first_term_start" => "2021-01-03" }.merge(fields))

  def test_service_line_counts_terms_in_words_through_ninth
    assert_equal "Serving a third term in the House; first term began in 2021.", service("chamber_terms" => 3)
    assert_equal "Serving an eighth term in the House; first term began in 2021.", service("chamber_terms" => 8)
    assert_equal "Serving a 10th term in the House; first term began in 2021.", service("chamber_terms" => 10)
    assert_equal "Serving an 11th term in the House; first term began in 2021.", service("chamber_terms" => 11)
    assert_equal "Serving an 18th term in the House; first term began in 2021.", service("chamber_terms" => 18)
    assert_equal "Serving a 21st term in the House; first term began in 2021.", service("chamber_terms" => 21)
  end

  def test_service_line_for_former_members_and_the_other_chamber
    assert_equal "Served 1 term in the House; first term began in 2021.",
                 service("chamber_terms" => 1, "is_current" => false)
    assert_equal "Serving a second term in the Senate; first term began in 2021. Also served in the House, 2013–2019.",
                 service("chamber" => "senate", "chamber_terms" => 2, "other_chamber_from_year" => 2013, "other_chamber_to_year" => 2019)
    assert_includes service("chamber_terms" => 2, "other_chamber_from_year" => 2019, "other_chamber_to_year" => 2019),
                    "Also served in the Senate, 2019."
    assert_nil service("chamber_terms" => nil)
  end

  def test_bio_keeps_fields_it_has_and_links_the_edition
    bio = Yan.member_bio(BIO)
    assert_equal %q(Of "Oak" <town>, CA; born in O'Fallon & Co, MO, May 1, 1970.), bio["opening"]
    assert_equal %w[Education Career], bio["rows"].map { |r| r["label"] }
    assert_equal "https://www.govinfo.gov/app/details/CDIR-2026-02-20", bio["source_url"]
    assert_nil Yan.member_bio(nil)
  end

  def test_member_page_shows_service_line_and_escaped_bio
    member = EscapingTest::MEMBER.merge("chamber_terms" => 3, "chamber_first_term_start" => "2021-01-03")
    pages = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       member_files: { "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "bio" => BIO } })
    html = pages.fetch("/members/Z000001/index.html")
    assert_includes html, "Serving a third term in the House; first term began in 2021."
    assert_includes html, %(<h2 id="bio-h" class="kicker soft">Before Congress</h2>)
    assert_includes html, "<p>Of &quot;Oak&quot; &lt;town&gt;, CA; born in O&#39;Fallon &amp; Co, MO, May 1, 1970.</p>"
    assert_includes html, "<div><dt>Career</dt><dd>teacher, 1992-2000</dd></div>"
    refute_includes html, "<dt>Military service</dt>"
    assert_includes html, %(<a class="link" href="https://www.govinfo.gov/app/details/CDIR-2026-02-20">Congressional Directory</a>, Feb. 20, 2026 edition.)
  end

  def test_member_page_without_a_bio_has_no_section
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       member_files: { "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "bio" => nil } })
    refute_includes pages.fetch("/members/Z000001/index.html"), "Before Congress"
  end
end

# Who leads each chamber: the block on /members/ and the line on member pages.
class LeadershipTest < Minitest::Test
  include SiteBuild

  def leader(id, chamber, *titles)
    { "bioguide_id" => id, "chamber" => chamber,
      "leadership_roles" => titles.map { |t| { "title" => t, "chamber" => chamber, "start" => "2025-01-03" } } }
  end

  def test_chamber_leaders_in_post_order_house_first
    leaders = Yan.chamber_leaders([
      leader("S1", "senate", "Senate Minority Whip"),
      leader("H2", "house", "House Majority Leader"),
      leader("H1", "house", "Speaker of the House"),
      leader("S2", "senate", "President Pro Tempore of the Senate", "Senate Republican Conference Chair"),
      { "bioguide_id" => "N1", "chamber" => "house", "leadership_roles" => nil },
      { "bioguide_id" => "N2", "chamber" => "house" }
    ])
    assert_equal %w[house senate], leaders.map { |c| c["chamber"] }
    assert_equal %w[House Senate], leaders.map { |c| c["name"] }
    rows = leaders.map { |c| c["rows"].map { |r| [r["label"], r["member"]["bioguide_id"]] } }
    # Posts no one holds are left out; party conference posts aren't listed here.
    assert_equal [[%w[Speaker H1], ["Majority leader", "H2"]],
                  [["President pro tempore", "S2"], ["Minority whip", "S1"]]], rows
  end

  def test_chamber_leaders_leave_out_a_chamber_with_none_and_nil_with_none_at_all
    assert_equal %w[senate], Yan.chamber_leaders([leader("S1", "senate", "Senate Majority Leader")]).map { |c| c["chamber"] }
    assert_nil Yan.chamber_leaders([leader("H1", "house", "House Democratic Caucus Chair"), { "bioguide_id" => "N1" }])
  end

  def leaders_block(html) = html[%r{<section class="leaders".*?</section>}m]

  # On /members/, ahead of the filters, with no data-rows: the list's
  # filters (status "current" by default) would hide them.
  def test_members_page_lists_leaders_and_member_page_shows_roles
    member = EscapingTest::MEMBER.merge(
      "leadership_roles" => [{ "title" => "Speaker of the House", "chamber" => "house", "start" => "2025-01-03" },
                             { "title" => "House Example Caucus Chair", "chamber" => "house", "start" => "2025-06-02" }]
    )
    pages = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]])
    list = pages.fetch("/members/index.html")
    block = leaders_block(list)
    assert_includes block, %(<h2 id="leaders-h" class="module-h">Who leads each chamber</h2>)
    assert_includes block, %(<div><dt>Speaker</dt><dd><a class="link" href="/members/Z000001/">Jane &quot;JJ&quot; &lt;jj&gt; O&#39;Jay &amp; Doe</a> <span class="small soft nums">(R-AL-4)</span></dd></div>)
    refute_includes block, "House Example Caucus Chair"
    refute_includes block, "data-row"
    assert_operator list.index(block), :<, list.index('<section class="filters"')
    profile = pages.fetch("/members/Z000001/index.html")
    assert_includes profile, %(<p class="term nums leader-role">Speaker of the House since Jan. 3, 2025</p>)
    assert_includes profile, %(<p class="term nums leader-role">House Example Caucus Chair since June 2, 2025</p>)
  end

  def test_members_page_names_a_leader_with_no_member_page_without_a_link
    speaker = { "title" => "Speaker of the House", "chamber" => "house", "start" => "2025-01-03" }
    leader = EscapingTest::MEMBER.merge("bioguide_id" => "Z000009", "official_full_name" => "New Leader",
                                        "leadership_roles" => [speaker])
    block = leaders_block(build_site([EscapingTest::MEMBER, leader], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/members/index.html"))
    assert_includes block, %(<div><dt>Speaker</dt><dd>New Leader <span class="small soft nums">(R-AL-4)</span></dd></div>)
    refute_includes block, %(href="/members/Z000009/")
  end

  def test_no_module_or_line_without_roles
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes pages.fetch("/members/index.html"), "Who leads each chamber"
    refute_includes pages.fetch("/members/Z000001/index.html"), "leader-role"
  end
end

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
    assert_includes without_footer(pages.fetch("/about/index.html")), %(<a href="/how/missed-votes/">How missed votes work</a>)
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
    assert_includes without_footer(pages.fetch("/about/index.html")), link
    assert_includes without_footer(pages.fetch("/how/bills/index.html")), link
  end

  def test_dictionary_links_name_existing_entries
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = pages.fetch("/how/voting/index.html").scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
  end

  def test_definitions_link_lands_on_about
    assert_includes without_footer(pages.fetch("/how/voting/index.html")), %(href="/about/#definitions")
    assert_includes pages.fetch("/about/index.html"), %(<section id="definitions">)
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
    %w[/about/ /how/bills/ /how/voting/].each { |url| assert_includes without_footer(pages.fetch("#{url}index.html")), link }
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
    %w[/about/ /how/house-and-senate/].each { |url| assert_includes without_footer(pages.fetch("#{url}index.html")), link }
  end
end

# Party caucuses and member organizations: linked from the footer.
class CaucusesPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_footer_links_it
    page = pages.fetch("/how/caucuses/index.html")
    assert_includes page, %(<h1 class="vote-h">Party caucuses and member organizations</h1>)
    assert_includes pages.fetch("/about/index.html"), %(<a href="/how/caucuses/">Party caucuses and member organizations</a>)
  end

  def test_internal_links_resolve
    page = pages.fetch("/how/caucuses/index.html")
    %w[/how/house-and-senate/ /how/dictionary/].each { |url| assert_includes pages.keys, "#{url}index.html" }
    page.scan(%r{href="(/how/[^"#]*)"}).flatten.each { |url| assert_includes pages.keys, "#{url}index.html" }
    %w[party cmos informal differences sources].each { |id| assert_includes page, %(<section id="#{id}">) }
  end
end

# When Congress meets: linked from the footer, and its dictionary links resolve.
class WhenCongressMeetsPageTest < Minitest::Test
  include SiteBuild

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_footer_links_it
    page = pages.fetch("/how/when-congress-meets/index.html")
    assert_includes page, %(<h1 class="vote-h">When Congress meets</h1>)
    assert_includes pages.fetch("/about/index.html"), %(<a href="/how/when-congress-meets/">When Congress meets</a>)
  end

  def test_dictionary_links_name_existing_entries
    ids = pages.fetch("/how/dictionary/index.html").scan(/<dt id="([^"]*)">/).flatten
    anchors = pages.fetch("/how/when-congress-meets/index.html").scan(%r{href="/how/dictionary/#([^"]*)"}).flatten
    refute_empty anchors
    anchors.each { |id| assert_includes ids, id }
  end
end

# Amendments between the House and Senate: linked from the footer, and its
# dictionary and section links resolve.
class AmendmentsBetweenChambersPageTest < Minitest::Test
  include SiteBuild

  PATH = "/how/amendments-between-chambers/index.html"

  def pages
    @@pages ||= build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
  end

  def test_page_builds_and_footer_links_it
    assert_includes pages.fetch(PATH), %(<h1 class="vote-h">Amendments between the House and Senate</h1>)
    assert_includes pages.fetch("/about/index.html"),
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

# Corrections to a vote's official record (yan.export.corrections) on its page.
class CorrectionsTest < Minitest::Test
  include SiteBuild

  MEMBER = EscapingTest::MEMBER
  CORRECTION = {
    "seen_on" => "2026-11-28",
    "fields" => { "nay_count" => [0, 1], "result" => ["Failed", "Passed"] },
    "positions" => { "Z000001" => ["Aye", "No"], "Z000009" => [nil, "No"] }
  }.freeze

  def test_view_labels_fields_in_tally_order_and_words_and_names_members
    by_id = { "Z000001" => MEMBER }
    view = Yan.corrections_view({ "corrections" => [CORRECTION] }, by_id, { "yes" => "Aye", "no" => "No" })
    assert_equal [{
      "seen_on" => "2026-11-28",
      "fields" => [{ "label" => "Result", "old" => "Failed", "new" => "Passed" },
                   { "label" => "No", "old" => "0", "new" => "1" }],
      "members" => [
        { "name" => MEMBER["official_full_name"], "url" => "/members/Z000001/", "code" => "R-AL-4",
          "old" => "Aye", "new" => "No" },
        # Not in the member data: last, the ID standing in for the name, no link.
        { "name" => "Z000009", "url" => nil, "code" => nil, "old" => "Not listed", "new" => "No" }
      ]
    }], view
    # Files from before corrections were kept.
    assert_equal [], Yan.corrections_view({}, by_id, {})
  end

  def test_a_corrected_vote_says_so_and_lists_the_changes
    plain = EscapingTest::VOTE.merge("vote_id" => "h119-1-0002", "roll_number" => 2)
    corrected = EscapingTest::DOC.merge("corrections" => [CORRECTION])
    built = build_site([MEMBER], [[EscapingTest::VOTE, corrected], [plain, EscapingTest::DOC.merge("corrections" => [])]])
    page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes page, %(<a class="link" href="#corrections">Corrected</a>)
    assert_includes page, %(<h3 class="kicker soft">Seen Nov. 28, 2026</h3>)
    assert_includes page, %(<li><span class="what">Result</span><span class="small soft nums">Failed → <strong>Passed</strong></span></li>)
    assert_includes page, %(<span class="small soft nums">Aye → <strong>No</strong></span>)
    assert_includes page, %(<li><span class="what">Z000009</span><span class="small soft nums">Not listed → <strong>No</strong></span></li>)
    # The corrections section comes before the official sources it points readers to.
    assert_operator page.index('id="corrections"'), :<, page.index('id="sources-h"')
    assert_includes assert_vote_toc_resolves(page), "corrections"
    plain_page = built.fetch("/votes/119/house/1/2/index.html")
    refute_includes plain_page, 'id="corrections"'
    refute_includes plain_page, 'href="#corrections"'
  end

  def test_record_list_is_newest_first_and_says_what_changed_in_general_terms
    votes = { "h119-1-0001" => EscapingTest::VOTE.merge("url" => "/votes/119/house/1/1/") }
    entries = [
      CORRECTION.merge("vote_id" => "h119-1-0001"),
      { "vote_id" => "h119-1-0001", "seen_on" => "2026-11-29", "fields" => {}, "positions" => { "Z000001" => %w[Aye No] } },
      # A vote no longer in votes.json: named by ID, no link.
      { "vote_id" => "s119-1-0009", "seen_on" => "2026-11-28", "fields" => { "yea_count" => [50, 51] }, "positions" => {} }
    ]
    assert_equal [
      { "seen_on" => "2026-11-29", "vote" => "House roll call 1, Jan. 3, 2025", "url" => "/votes/119/house/1/1/#corrections",
        "what" => "1 member's position" },
      # Same day: the later entry in the log first.
      { "seen_on" => "2026-11-28", "vote" => "s119-1-0009", "url" => nil, "what" => "Counts" },
      { "seen_on" => "2026-11-28", "vote" => "House roll call 1, Jan. 3, 2025", "url" => "/votes/119/house/1/1/#corrections",
        "what" => "Result, counts, 2 members' positions" }
    ], Yan.record_corrections(entries, votes)
    # Before the pipeline first exports the log.
    assert_equal [], Yan.record_corrections(nil, votes)
  end

  def test_corrections_page_lists_record_changes_and_says_when_a_list_is_empty
    built = build_site([MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       corrections: [CORRECTION.merge("vote_id" => "h119-1-0001")])
    page = without_footer(built.fetch("/corrections/index.html"))
    assert_includes page, %(<li><strong>Nov. 28, 2026</strong>: <a href="/votes/119/house/1/1/#corrections">House roll call 1, Jan. 3, 2025</a>. Result, counts, 2 members&#39; positions changed.</li>)
    # _data/corrections.yml starts empty.
    assert_includes page, "No errors have been corrected so far."
    refute_includes page, "No changes to the official record"
    assert_includes built.fetch("/about/index.html"), %(<a href="/corrections/">Corrections</a>)
    assert_includes built.fetch("/index.html")[%r{<footer.*</footer>}m], %(<a href="/corrections/">Corrections</a>)

    empty = without_footer(build_site([MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/corrections/index.html"))
    assert_includes empty, "No changes to the official record have been seen so far."
  end

  def test_member_page_says_the_record_gives_no_reason_for_a_missed_vote
    member = MEMBER.merge(MemberCongressesTest::STATS_119)
    html = build_site([member], [[EscapingTest::VOTE, EscapingTest::DOC]]).fetch("/members/Z000001/index.html")
    assert_includes html, %(The official record does not give a reason for a missed vote. <a class="link" href="/how/missed-votes/">How missed votes work</a>)
  end
end

# /committees/, a page per committee from committees.json, and the Committees
# section of member profiles from member files' `committees`.
class CommitteesTest < Minitest::Test
  include SiteBuild

  MEMBER = EscapingTest::MEMBER
  # A senator with no roll calls, so no member page to link to.
  SENATOR = {
    "bioguide_id" => "Y000001", "first_name" => "Sam", "last_name" => "Young", "party" => "D", "caucus_party" => "D",
    "chamber" => "senate", "state" => "AL", "district" => nil, "is_current" => true, "is_voting_member" => true
  }.freeze

  def assignment(id, side, rank, title = nil) = { "bioguide_id" => id, "side" => side, "rank" => rank, "title" => title }

  COMMITTEE = {
    "committee_id" => "HSZZ", "chamber" => "house", "name" => %q(House Committee on "Zz" <zz> O'Zed & Co),
    "url" => "https://zz.house.gov", "minority_url" => "javascript:alert(1)",
    "jurisdiction" => %q(Jurisdiction over "Zz" <zz> O'Zed & Co matters.), "jurisdiction_source" => "https://zz.house.gov/about",
    "member_count" => 3,
    "members" => [
      # Out of rank order, and one ID members.json doesn't have.
      { "bioguide_id" => "X999999", "side" => "minority", "rank" => 2, "title" => nil },
      { "bioguide_id" => "Y000001", "side" => "minority", "rank" => 1, "title" => "Ranking Member" },
      { "bioguide_id" => "Z000001", "side" => "majority", "rank" => 1, "title" => %q(Chair "Zz" <zz> O'Zed & Co) }
    ],
    "subcommittees" => [
      { "committee_id" => "HSZZ01", "name" => %q(Subcommittee "Zz" <zz> O'Zed & Co), "member_count" => 1,
        "members" => [{ "bioguide_id" => "Z000001", "side" => "majority", "rank" => 1, "title" => "Vice Chair" }] }
    ]
  }.freeze

  JOINT = {
    "committee_id" => "JSZZ", "chamber" => "joint", "name" => "Joint Committee on Zz", "url" => nil, "minority_url" => nil,
    "jurisdiction" => nil, "jurisdiction_source" => nil, "member_count" => 2, "subcommittees" => [],
    "members" => [{ "bioguide_id" => "Y000001", "side" => "majority", "rank" => 1, "title" => "Chairman" },
                  { "bioguide_id" => "Z000001", "side" => "minority", "rank" => 1, "title" => nil }]
  }.freeze

  MEMBER_COMMITTEES = [
    { "committee_id" => "HSZZ", "name" => COMMITTEE["name"], "chamber" => "house", "parent_committee_id" => nil,
      "parent_name" => nil, "side" => "majority", "rank" => 1, "title" => "Chair" },
    { "committee_id" => "HSZZ01", "name" => "Subcommittee on Zz", "chamber" => "house", "parent_committee_id" => "HSZZ",
      "parent_name" => COMMITTEE["name"], "side" => "majority", "rank" => 1, "title" => "Vice Chair" },
    # Not on its committee's page (out of step, or a bad ID), so not linked.
    { "committee_id" => %q(HSZZ09"><x), "name" => "Subcommittee on Ww", "chamber" => "house", "parent_committee_id" => "HSZZ",
      "parent_name" => COMMITTEE["name"], "side" => "majority", "rank" => 2, "title" => nil },
    # A subcommittee without its committee, on a committee with no page here.
    { "committee_id" => "HSYY02", "name" => "Subcommittee on Yy", "chamber" => "house", "parent_committee_id" => "HSYY",
      "parent_name" => "House Committee on Yy", "side" => "minority", "rank" => 3, "title" => nil }
  ].freeze

  def build(committees: [COMMITTEE, JOINT], member_committees: MEMBER_COMMITTEES)
    build_site([MEMBER, SENATOR], [[EscapingTest::VOTE, EscapingTest::DOC]], committees: committees,
               member_files: { "Z000001" => { "sponsored" => nil, "cosponsored" => nil, "committees" => member_committees } })
  end

  def test_committee_ids_are_checked_before_they_make_a_path
    assert_equal "/committees/HSAG/", Yan.committee_url("HSAG")
    ["hsag", "HSAG15", "HSAG/..", "XSAG", "", nil].each do |id|
      assert_raises(ArgumentError, id.inspect) { Yan.committee_url(id) }
    end
    assert_equal "HSAG15", Yan.subcommittee_anchor("HSAG15", "HSAG")
    ["HSBA15", "HSAG1", "HSAG15x", nil].each do |id|
      assert_raises(ArgumentError, id.inspect) { Yan.subcommittee_anchor(id, "HSAG") }
    end
  end

  def test_committees_view_splits_sides_by_rank_and_checks_links
    by_id = { "Z000001" => { "last_name" => "Doe" }, "Y000001" => { "last_name" => "Young" } }
    c = Yan.committees_view([COMMITTEE], by_id).first
    assert_equal "/committees/HSZZ/", c["url"]
    assert_equal "House", c["chamber_name"]
    assert_equal "https://zz.house.gov", c["official_url"]
    assert_nil c["minority_url"]
    assert_equal [by_id["Z000001"]], c["sides"]["majority"].map { |r| r["member"] }
    assert_equal [by_id["Y000001"]], c["sides"]["minority"].map { |r| r["member"] }
    assert_equal "Ranking Member", c["sides"]["minority"].first["title"]
    assert_equal [{ "committee_id" => "HSZZ01", "url" => "/committees/HSZZ/#HSZZ01" }],
                 c["subcommittees"].map { |s| s.slice("committee_id", "url") }
    refute c.key?("members")
    assert_equal [], Yan.committees_view(nil, by_id)
  end

  def test_member_committees_groups_subcommittees_under_their_committee
    pages = Yan.committees_view([COMMITTEE], {}).to_h { |c| [c["committee_id"], c] }
    groups = Yan.member_committees(MEMBER_COMMITTEES, pages)
    assert_equal [COMMITTEE["name"], "House Committee on Yy"], groups.map { |g| g["name"] }
    assert_equal ["/committees/HSZZ/", nil], groups.map { |g| g["url"] }
    assert_equal ["Chair", nil], groups.map { |g| g["title"] }
    assert_equal [[{ "name" => "Subcommittee on Zz", "title" => "Vice Chair", "url" => "/committees/HSZZ/#HSZZ01" },
                   { "name" => "Subcommittee on Ww", "title" => nil, "url" => nil }],
                  [{ "name" => "Subcommittee on Yy", "title" => nil, "url" => nil }]], groups.map { |g| g["subcommittees"] }
    assert_equal [], Yan.member_committees(nil, pages)
  end

  def test_committee_sides_order_is_rank_then_name_then_id_and_drops_unknown_sides
    by_id = %w[A1 A2 B1 C1].to_h { |id| [id, { "bioguide_id" => id, "last_name" => id[0] }] }
    list = [assignment("C1", "majority", nil), assignment("A2", "majority", 2), assignment("A1", "majority", 2),
            assignment("B1", "majority", 1), assignment("C1", "other", 1)]
    sides = Yan.committee_sides(list, by_id)
    assert_equal %w[B1 A1 A2 C1], sides["majority"].map { |r| r["member"]["bioguide_id"] }
    assert_equal [], sides["minority"]
    assert_equal %w[majority minority], sides.keys
    assert_raises(KeyError) { Yan.committees_view([COMMITTEE.merge("chamber" => "other")], by_id) }
  end

  # Committee pages are data pages: their own "Show" type, without the explainers' search weight.
  def test_committee_pages_search_as_committees_without_extra_weight
    built = build
    ["/committees/HSZZ/index.html", "/committees/index.html"].each do |path|
      assert_includes built.fetch(path), %(<span hidden data-pagefind-filter="Show:Committees"></span>), path
      refute_includes built.fetch(path), 'data-pagefind-weight="4"', path
      assert_includes built.fetch(path), '<a href="/members/" aria-current="page">Members</a>', path
    end
  end

  def test_committee_pages_list_members_by_side_and_escape_text
    built = build
    page = without_footer(built.fetch("/committees/HSZZ/index.html"))
    assert_includes page, %(<h1 class="vote-h">House Committee on &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</h1>)
    assert_includes page, %(<p class="soft">Jurisdiction over &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co matters.</p>)
    assert_includes page, %(<a class="link" href="https://zz.house.gov">Committee website</a>)
    assert_includes page, %(<a class="link" href="https://zz.house.gov/about">Jurisdiction source</a>)
    refute_includes page, "javascript:"
    assert_includes page, "2 members"
    majority = page[/id="members-majority".*?<\/ul>/m]
    assert_includes majority, %(<a class="headline-link" href="/members/Z000001/">)
    assert_includes majority, "Chair &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"
    # No roll calls, so no page: the row is text.
    minority = page[/id="members-minority".*?<\/ul>/m]
    assert_includes minority, %(<span class="row">)
    refute_includes minority, "/members/Y000001/"
    assert_includes minority, "Ranking Member"
    assert_includes page, %(<details class="crs" id="HSZZ01">)
    assert_includes page, "Subcommittee &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"
    assert_includes page, %(id="HSZZ01-majority")
    ["O'Zed", "& Co", "<zz>", %("Zz")].each { |raw| refute_includes page, raw }

    # Joint committees name each member's chamber.
    joint = built.fetch("/committees/JSZZ/index.html")
    assert_includes joint, %(<span class="kicker muted">U.S. Senate · Chairman</span>)
    assert_includes joint, %(<span class="kicker muted">U.S. House</span>)
    refute_includes joint, "Subcommittees"
    assert_includes joint, %(<meta name="description" content="Members of the Joint Committee on Zz, as published by congress-legislators.">)
    assert_includes page, %(content="Members and subcommittees of the House Committee on &quot;Zz&quot;)

    index = without_footer(built.fetch("/committees/index.html"))
    assert_includes index, %(<a class="link" href="/committees/HSZZ/">House Committee on &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</a>)
    assert_includes index, "· 2 members · 1 subcommittee</span>"
    # The subcommittee is listed under its committee, linking to its section.
    assert_includes index, %(<a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</a>)
    refute_includes index, "<zz>"
    assert_includes index, %(<h2 id="joint-h" class="section-h">Joint committees</h2>)
    refute_includes index, %(id="senate-h")
    assert_includes built.fetch("/index.html")[%r{<footer.*</footer>}m], %(<a href="/committees/">Committees</a>)
    assert_includes built.fetch("/members/index.html"), %(<a href="/committees/">committees and their members</a>)
  end

  def test_member_profile_lists_committees_with_titles_and_subcommittees
    section = build.fetch("/members/Z000001/index.html")[%r{<section aria-labelledby="committees-h".*?</section>}m]
    assert_includes section, %(<a class="link" href="/committees/HSZZ/">House Committee on &quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co</a> · Chair)
    assert_includes section, %(<li class="small"><a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee on Zz</a> · Vice Chair</li>)
    assert_includes section, %(<li class="small">Subcommittee on Ww</li>)
    refute_includes section, "HSZZ09"
    # No page for that committee here, so names without links.
    assert_includes section, "House Committee on Yy\n"
    assert_includes section, %(<li class="small">Subcommittee on Yy</li>)
  end

  def test_no_section_or_pages_without_assignments_or_the_file
    built = build_site([MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    assert_includes built.fetch("/committees/index.html"), "Committee lists aren't available yet."
    assert_equal ["/committees/index.html"], built.keys.grep(%r{\A/committees/})
    refute_includes built.fetch("/members/Z000001/index.html"), "committees-h"
    refute_includes build(member_committees: []).fetch("/members/Z000001/index.html"), "committees-h"
  end
end

class ClosedMeetingsTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 1, 12, 0, 0, "-05:00")
  ODD = %q("Zz" <zz> O'Zed & Co)

  def meeting(id, chamber, time, committees: [], status: "scheduled", **rest)
    { "meeting_id" => id, "chamber" => chamber, "congress" => 119, "meeting_time_et" => time,
      "meeting_date" => time[0, 10], "meeting_type" => chamber == "senate" ? "Closed Hearing" : "Hearing",
      "meeting_status" => status, "title" => "Closed briefing", "building" => nil, "room" => nil,
      "closed_basis" => chamber == "senate" ? "type" : "title", "url" => "https://www.congress.gov/event/x",
      "committees" => committees }.merge(rest.transform_keys(&:to_s))
  end

  # Earliest first, as the export lists them.
  MEETINGS = [
    { id: "s-1", chamber: "senate", time: "2026-11-23T10:00:00" }, # more than a week back: left out
    { id: "s-2", chamber: "senate", time: "2026-11-25T10:00:00" },
    { id: "h-3", chamber: "house", time: "2026-11-30T14:00:00" },
    { id: "s-4", chamber: "senate", time: "2026-12-01T14:15:00" },
    { id: "h-5", chamber: "house", time: "2026-12-01T09:30:00" },
    { id: "s-6", chamber: "senate", time: "2026-12-02T12:00:00" }
  ].freeze

  def test_upcoming_recent_and_today_by_chamber
    meetings = MEETINGS.map { |m| meeting(m[:id], m[:chamber], m[:time]) }
    view = Yan.closed_meetings(meetings, {}, NOW)
    assert_equal %w[s-4 h-5 s-6], view["upcoming"].map { |l| l["meeting_id"] }
    assert_equal %w[h-3 s-2], view["recent"].map { |l| l["meeting_id"] }
    assert_equal({ "house" => %w[h-5], "senate" => %w[s-4] }, view["today"].transform_values { |l| l.map { |x| x["meeting_id"] } })
    s4 = view["upcoming"].first
    assert_equal ["2026-12-01", "2:15 p.m. ET", "Tuesday, Dec. 1, 2026", "Senate", nil],
                 s4.values_at("date", "time", "day", "chamber_name", "status")
    assert_equal({ "upcoming" => [], "recent" => [], "today" => { "house" => [], "senate" => [] } },
                 Yan.closed_meetings(nil, {}, NOW))
  end

  def test_status_place_url_and_committee_links
    committees = { "SSFR" => { "url" => "/committees/SSFR/",
                               "subcommittees" => [{ "committee_id" => "SSFR09", "url" => "/committees/SSFR/#SSFR09" }] } }
    m = meeting("s-1", "senate", "2026-12-01T14:15:00", status: "postponed", building: "Capitol Visitor Center (Senate side)",
                room: "217", url: "javascript:alert(1)",
                committees: [{ "committee_id" => "SSFR", "name" => "Foreign Relations" },
                             { "committee_id" => "SSFR09", "name" => "A subcommittee" },
                             { "committee_id" => "SSFR77", "name" => "A subcommittee not listed" },
                             { "committee_id" => nil, "name" => "Not in congress-legislators" }])
    line = Yan.closed_meetings([m], committees, NOW)["upcoming"].first
    assert_equal "Postponed", line["status"]
    assert_equal "Capitol Visitor Center (Senate side), 217", line["place"]
    assert_nil line["url"]
    assert_equal ["/committees/SSFR/", "/committees/SSFR/#SSFR09", nil, nil], line["committees"].map { |c| c["url"] }
    assert_nil Yan.closed_meetings([meeting("s-2", "senate", "2026-12-01T10:00:00", room: "")], {}, NOW)["upcoming"].first["place"]
  end

  def test_schedule_and_board_show_them_with_text_escaped
    odd = meeting("s-4", "senate", "2026-12-01T14:15:00", title: "Briefing on #{ODD}", building: ODD, room: "217",
                  meeting_type: "Closed #{ODD}", committees: [{ "committee_id" => nil, "name" => "Committee on #{ODD}" }])
    meetings = [meeting("s-2", "senate", "2026-11-25T10:00:00"), odd,
                meeting("h-5", "house", "2026-12-01T09:30:00", status: "postponed",
                        committees: [{ "committee_id" => nil, "name" => "House Committee on Zz" }])]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", closed_meetings: meetings)
    esc = "&quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"

    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="closed".*?</section>}m]
    assert_includes schedule, "Coming up"
    assert_includes schedule, "Earlier"
    assert_includes schedule, "Senate · Tuesday, Dec. 1, 2026, 2:15 p.m. ET · Closed #{esc}"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/x">Briefing on #{esc}</a>)
    assert_includes schedule, "Committee on #{esc}"
    assert_includes schedule, "#{esc}, 217"
    assert_includes schedule, "House · Tuesday, Dec. 1, 2026, 9:30 a.m. ET · Hearing · Postponed"
    refute_includes schedule, ODD

    refute_match(/closed committee meetings/i, built.fetch("/index.html"))

    today = built.fetch("/board/index.html")[%r{<section class="board-screen" data-screen="today".*?</section>}m]
    assert_includes today, "Closed committee meetings: 1"
    # Nothing more to list: the "And N more." line is there, hidden and
    # empty, for board.js to fill in if it drops items to fit the screen.
    assert_includes today, '<p class="small muted nums" data-trim-more hidden></p>'
    refute_includes today, "more.</p>"
    assert_includes today, "2:15 p.m. ET · Closed #{esc}"
    refute_includes today, "Briefing on"
    refute_includes today, ODD
  end

  # Blank values count as missing; a committee without a name is dropped;
  # canceled meetings are left out of the day's lists.
  def test_blank_values_no_committees_and_canceled_meetings
    blank = meeting("s-1", "senate", "2026-12-01T10:00:00", status: nil, meeting_type: " ", title: "",
                    committees: [{ "committee_id" => "SSFR", "name" => " " }])
    line = Yan.closed_meetings([blank], {}, NOW)["upcoming"].first
    assert_equal [nil, nil, nil, []], line.values_at("status", "type", "title", "committees")
    untitled = meeting("s-2", "senate", "2026-12-01T11:00:00", status: "", title: "A closed briefing")
    assert_equal ["A closed briefing", nil], Yan.closed_meetings([untitled], {}, NOW)["upcoming"].first.values_at("title", "status")
    canceled = meeting("s-3", "senate", "2026-12-01T12:00:00", status: "canceled")
    view = Yan.closed_meetings([untitled, canceled], {}, NOW)
    assert_equal %w[s-2 s-3], view["upcoming"].map { |l| l["meeting_id"] }
    assert_equal %w[s-2], view["today"]["senate"].map { |l| l["meeting_id"] }
    assert_equal [], view["today"]["house"]
    # A committee page without a subcommittees list doesn't stop the build.
    sub = { "committee_id" => "SSFR09", "name" => "A subcommittee" }
    assert_nil Yan.closed_meeting_committee(sub, { "SSFR" => { "url" => "/committees/SSFR/" } })["url"]
  end

  def test_pages_with_blank_fields_more_than_three_meetings_and_one_chamber
    committee = ->(n) { [{ "committee_id" => nil, "name" => "Committee #{n}" }] }
    meetings = [meeting("s-1", "senate", "2026-12-01T09:00:00", status: nil, meeting_type: "", title: "Untitled briefing"),
                *(2..5).map { |n| meeting("s-#{n}", "senate", "2026-12-01T1#{n}:00:00", committees: committee.(n)) },
                meeting("s-6", "senate", "2026-12-01T16:00:00", status: "canceled", committees: committee.(6))]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 08:00:00 -0500", closed_meetings: meetings)

    # Closed meetings alone, with no hearings, still give the page its Committees tab.
    page = built.fetch("/schedule/index.html")
    assert_equal %w[floor committees], page.scan(/data-panel-tab="(\w+)"/).flatten
    assert_match %r{<div id="committees" data-panel>\s*<section class="section" id="closed"}, page
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="closed".*?</section>}m]
    first = schedule[%r{<li class="closed-item".*?</li>}m]
    assert_includes first, "Senate · Tuesday, Dec. 1, 2026, 9 a.m. ET</span>"
    assert_includes first, %(<span class="t"><a class="link" href="https://www.congress.gov/event/x">Untitled briefing</a></span>)
    assert_equal 1, first.scan("Untitled briefing").size
    assert_includes schedule, "Committee 6"
    assert_includes schedule, "Canceled"

    today = built.fetch("/board/index.html")[%r{<section class="board-screen" data-screen="today".*?</section>}m]
    assert_includes today, "Closed committee meetings: 5"
    assert_includes today, "And 2 more."
    assert_equal 1, today.scan("Closed committee meetings:").size
  end

  def test_no_section_or_lines_without_the_file
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes built.fetch("/schedule/index.html"), "closed-h"
    # Nothing but the floor: no tab row.
    refute_includes built.fetch("/schedule/index.html"), "data-panel-tab"
    refute_includes built.fetch("/board/index.html"), "Closed committee meetings:"
  end
end

class HearingsTest < Minitest::Test
  include SiteBuild

  NOW = Time.new(2026, 12, 1, 12, 0, 0, "-05:00")
  ODD = %q("Zz" <zz> O'Zed & Co)
  ESC = "&quot;Zz&quot; &lt;zz&gt; O&#39;Zed &amp; Co"

  def hearing(id, chamber, time, committees: [], witnesses: [], **rest)
    { "meeting_id" => id, "chamber" => chamber, "congress" => 119, "meeting_time_et" => time,
      "meeting_date" => time[0, 10], "meeting_type" => chamber == "senate" ? "Open Hearing" : "Hearing",
      "meeting_status" => "scheduled", "title" => "Hearing #{id}", "building" => nil, "room" => nil,
      "url" => "https://www.congress.gov/event/#{id}", "committees" => committees,
      "witnesses" => witnesses }.merge(rest.transform_keys(&:to_s))
  end

  def zz(sub = nil) = [{ "committee_id" => "HSZZ#{sub}", "name" => sub ? "Subcommittee on Zz" : "Zz" }]

  def test_this_week_by_day_and_each_committees_upcoming_and_earlier
    hearings = [
      hearing("h-1", "house", "2026-11-20T10:00:00", committees: zz),
      hearing("h-2", "house", "2026-11-30T10:00:00", committees: zz("01")),
      hearing("s-3", "senate", "2026-12-01T09:00:00"),
      hearing("h-4", "house", "2026-12-01T10:00:00", committees: zz + [{ "committee_id" => "HSZZ01", "name" => "Sub" }]),
      hearing("h-5", "house", "2026-12-07T10:00:00", committees: zz, meeting_status: "canceled"),
      hearing("h-6", "house", "2026-12-08T10:00:00", committees: zz) # past the week
    ]
    view = Yan.hearings(hearings, {}, NOW)
    assert_equal [["Tuesday, Dec. 1, 2026", %w[s-3 h-4]], ["Monday, Dec. 7, 2026", %w[h-5]]],
                 view["week"].map { |d| [d["day"], d["hearings"].map { |h| h["meeting_id"] }] }
    assert_equal "Canceled", view["week"].last["hearings"].first["status"]
    zz_view = view["by_committee"]["HSZZ"]
    assert_equal %w[h-4 h-5 h-6], zz_view["upcoming"].map { |h| h["meeting_id"] }
    # Latest first; a subcommittee's hearing counts for its committee, once.
    assert_equal %w[h-2 h-1], zz_view["earlier"].map { |h| h["meeting_id"] }
    assert_equal 2, zz_view["earlier_total"]
    assert_equal ["HSZZ"], view["by_committee"].keys
    assert_equal({ "week" => [], "by_committee" => {} }, Yan.hearings(nil, {}, NOW))
  end

  def test_a_joint_hearing_listed_once_per_committee_is_one_line
    w = [{ "name" => "Mr. A", "organization" => "Org", "position" => nil }]
    a = hearing("h-1", "house", "2026-12-02T13:00:00", room: "2154", title: "Joint", witnesses: w,
                committees: [{ "committee_id" => "HSGO05", "name" => "Sub 5" }])
    b = hearing("h-2", "house", "2026-12-02T13:00:00", room: "2154", title: "Joint", witnesses: w,
                committees: [{ "committee_id" => "HSGO12", "name" => "Sub 12" }],
                video_url: "https://www.youtube.com/watch?v=b")
    other_room = hearing("h-3", "house", "2026-12-02T13:00:00", room: "2128", title: "Joint")
    canceled = hearing("h-4", "house", "2026-12-02T13:00:00", room: "2154", title: "Joint", meeting_status: "canceled")
    untitled = [5, 6].map { |n| hearing("h-#{n}", "house", "2026-12-02T13:00:00", room: nil, title: nil) }
    day = Yan.hearings([a, b, other_room, canceled, *untitled], {}, NOW)["week"].first["hearings"]
    assert_equal %w[h-1 h-3 h-4 h-5 h-6], day.map { |h| h["meeting_id"] }
    assert_equal ["Sub 5", "Sub 12"], day.first["committees"].map { |c| c["name"] }
    assert_equal ["Mr. A"], day.first["witnesses"].map { |x| x["name"] }
    assert_equal ["HSGO"], day.first["committee_ids"]
    # Either listing's video serves the merged line.
    assert_equal "https://www.youtube.com/watch?v=b", day.first["video_url"]
    assert_nil day[1]["video_url"]
  end

  def open_meeting(id, chamber, time, type, **rest)
    hearing(id, chamber, time, meeting_type: type, title: "Meeting #{id}", **rest).except("witnesses")
  end

  def test_open_meetings_are_listed_with_hearings_in_time_order_and_labeled_by_type
    hearings = [hearing("h-1", "house", "2026-12-01T10:00:00", committees: zz),
                hearing("s-2", "senate", "2026-12-01T14:00:00")]
    meetings = [open_meeting("h-3", "house", "2026-12-01T10:00:00", "Markup", committees: zz("01")),
                open_meeting("s-4", "senate", "2026-12-01T09:30:00", " Open Business Meeting "),
                open_meeting("h-5", "house", "2026-12-02T10:00:00", "Meeting"),
                open_meeting("h-6", "house", "2026-12-02T11:00:00", nil),
                open_meeting("h-7", "house", "2026-11-20T10:00:00", "Markup", committees: zz)]
    view = Yan.hearings(hearings, {}, NOW, meetings)
    lines = view["week"].flat_map { |d| d["hearings"] }
    # A hearing comes first at the same start.
    assert_equal %w[s-4 h-1 h-3 s-2 h-5 h-6], lines.map { |l| l["meeting_id"] }
    assert_equal ["Business meeting", "Hearing", "Markup", "Hearing", "Meeting", nil], lines.map { |l| l["kind"] }
    assert_equal [false, true, false, true, false, false], lines.map { |l| l["hearing"] }
    assert_equal "Business meeting", Yan.meeting_kind("OPEN BUSINESS MEETING")
    assert_equal [], lines.first["witnesses"]
    zz_view = view["by_committee"]["HSZZ"]
    assert_equal %w[h-1 h-3], zz_view["upcoming"].map { |l| l["meeting_id"] }
    assert_equal %w[h-7], zz_view["earlier"].map { |l| l["meeting_id"] }
    # With no hearings file, the meetings still show.
    assert_equal %w[s-4 h-3], Yan.hearings(nil, {}, NOW, meetings)["week"].first["hearings"].map { |l| l["meeting_id"] }
  end

  def test_a_hearing_and_a_meeting_alike_are_never_merged
    a = hearing("h-1", "house", "2026-12-01T10:00:00", room: "2154", title: "Same")
    b = open_meeting("h-2", "house", "2026-12-01T10:00:00", "Markup", room: "2154", title: "Same")
    lines = Yan.hearings([a], {}, NOW, [b])["week"].first["hearings"]
    assert_equal %w[h-1 h-2], lines.map { |l| l["meeting_id"] }
  end

  def test_board_lists_hearings_only
    meetings = [open_meeting("h-2", "house", "2026-12-01T09:00:00", "Markup")]
    board = Yan.board_hearings(Yan.hearings([hearing("h-1", "house", "2026-12-01T10:00:00")], {}, NOW, meetings)["week"])
    assert_equal %w[h-1], board["chambers"].first["days"].flat_map { |d| d["hearings"] }.map { |l| l["meeting_id"] }
    assert_equal 0, board["chambers"].first["more"]
    assert_nil Yan.board_hearings(Yan.hearings(nil, {}, NOW, meetings)["week"])
  end

  def test_schedule_and_committee_page_show_open_meetings_labeled_with_text_escaped
    odd = open_meeting("h-1", "house", "2026-12-01T10:00:00", "Markup", title: "Markup of #{ODD}",
                       committees: [{ "committee_id" => "HSZZ01", "name" => "Subcommittee on #{ODD}" }])
    senate = open_meeting("s-2", "senate", "2026-12-02T09:30:00", "Open Business Meeting", title: nil)
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE],
                       open_meetings: [odd, senate])
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, "Committee hearings and markups this week"
    assert_includes schedule, "House · Markup · 10 a.m. ET"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/h-1">Markup of #{ESC}</a>)
    # An untitled meeting is named by its type.
    assert_includes schedule, "Senate · Business meeting · 9:30 a.m. ET"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/s-2">Business meeting</a>)
    refute_includes schedule, "<summary>"
    refute_includes schedule, ODD
    # Only hearings go on the board, so there's no board screen or link.
    refute_includes schedule, "screen=hearings"
    refute_includes built.fetch("/board/index.html"), 'data-screen="hearings"'

    page = built.fetch("/committees/HSZZ/index.html")[%r{<section aria-labelledby="hearings-h".*?</section>}m]
    assert_includes page, "Hearings and markups"
    assert_includes page, "House · Markup · Tuesday, Dec. 1, 2026, 10 a.m. ET"
    refute_includes page, ODD
  end

  def test_earlier_hearings_are_capped_per_committee
    many = (1..25).map { |n| hearing("h-#{n}", "house", format("2026-11-%02dT10:00:00", n), committees: zz) }
    zz_view = Yan.hearings(many, {}, NOW)["by_committee"]["HSZZ"]
    assert_equal Yan::COMMITTEE_HEARINGS_EARLIER, zz_view["earlier"].size
    assert_equal "h-25", zz_view["earlier"].first["meeting_id"]
    assert_equal 25, zz_view["earlier_total"]
  end

  def test_witnesses_as_listed_with_blank_values_dropped
    h = hearing("h-1", "house", "2026-12-01T10:00:00", witnesses: [
      { "name" => "Ms. A", "organization" => "Org A", "position" => "Director" },
      { "name" => "Mr. B", "organization" => " ", "position" => nil },
      { "name" => " ", "organization" => "Nobody named" }
    ])
    line = Yan.hearings([h], {}, NOW)["week"].first["hearings"].first
    assert_equal [{ "name" => "Ms. A", "detail" => "Director, Org A" }, { "name" => "Mr. B", "detail" => nil }],
                 line["witnesses"]
  end

  def test_schedule_and_committee_page_show_them_with_text_escaped
    odd = hearing("h-1", "house", "2026-12-01T10:00:00", title: "Hearing on #{ODD}", building: ODD, room: "2128",
                  committees: [{ "committee_id" => "HSZZ01", "name" => "Subcommittee on #{ODD}" }],
                  witnesses: [{ "name" => "Ms. #{ODD}", "organization" => ODD, "position" => "Director" }],
                  video_url: "https://www.youtube.com/watch?v=a&t=\"1\"")
    senate = hearing("s-2", "senate", "2026-12-02T09:30:00", url: "javascript:alert(1)",
                     video_url: "javascript:alert(2)")
    earlier = hearing("h-3", "house", "2026-11-20T10:00:00", committees: zz,
                      video_url: "https://www.senate.gov/isvp/?comm=zz")
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE],
                       hearings: [earlier, odd, senate])

    # Hearings sit in the Committees panel, with a tab for it.
    page = built.fetch("/schedule/index.html")
    assert_includes page, '<button type="button" data-panel-tab="committees" aria-controls="committees" aria-pressed="false">Committees</button>'
    assert_match %r{<div id="committees" data-panel>\s*<section class="section" id="hearings"}, page
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, "Tuesday, Dec. 1, 2026"
    assert_includes schedule, "House · Hearing · 10 a.m. ET"
    assert_includes schedule, %(<a class="link" href="https://www.congress.gov/event/h-1">Hearing on #{ESC}</a>)
    assert_includes schedule, %(<a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee on #{ESC}</a>) +
                              %(<span class="muted"> (House Committee on #{ESC})</span>)
    # The video links out beside the place, escaped.
    assert_includes schedule, %(#{ESC}, 2128 · <a class="link" href="https://www.youtube.com/watch?v=a&amp;t=&quot;1&quot;">Video</a>)
    assert_includes schedule, "<summary>1 witness</summary>"
    assert_includes schedule, "Ms. #{ESC}<span class=\"muted\">, Director, #{ESC}</span>"
    # A link that isn't the web's is dropped; the title stays.
    assert_includes schedule, "Senate · Hearing · 9:30 a.m. ET"
    refute_includes schedule, "javascript:"
    refute_includes schedule, "h-3"
    refute_includes schedule, ODD

    page = built.fetch("/committees/HSZZ/index.html")[%r{<section aria-labelledby="hearings-h".*?</section>}m]
    assert_includes page, "Coming up"
    assert_includes page, "House · Hearing · Tuesday, Dec. 1, 2026, 10 a.m. ET"
    assert_includes page, "Earlier"
    assert_includes page, "Hearing h-3"
    # With no place listed, the video has the line to itself.
    assert_includes page, %(<span class="small muted"><a class="link" href="https://www.senate.gov/isvp/?comm=zz">Video</a></span>)
    refute_includes page, "Hearing s-2"
    refute_includes page, ODD
  end

  def test_nothing_shown_without_hearings
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE])
    refute_includes built.fetch("/schedule/index.html"), "hearings-h"
    refute_includes built.fetch("/committees/HSZZ/index.html"), "hearings-h"
    refute_includes built.fetch("/board/index.html"), 'data-screen="hearings"'
    refute_includes built.fetch("/keep-up/index.html"), "screen=hearings"
  end

  # The board screen: per chamber, the first few of the week's hearings by day,
  # canceled ones left out, and a count of the rest; nil with none at all.
  def test_board_hearings_per_chamber_capped_without_canceled
    shown = Yan::BOARD_HEARINGS_SHOWN
    house = (1..shown + 2).map { |n| hearing("h-#{n}", "house", format("2026-12-%02dT10:00:00", n.clamp(1, 3))) }
    canceled = hearing("h-0", "house", "2026-12-01T09:00:00", meeting_status: "canceled")
    postponed = hearing("s-1", "senate", "2026-12-02T09:30:00", meeting_status: "postponed")
    board = Yan.board_hearings(Yan.hearings([canceled, *house, postponed], {}, NOW)["week"])
    house_view, senate_view = board["chambers"]
    assert_equal %w[house senate], board["chambers"].map { |c| c["chamber"] }
    assert_equal [["Tuesday, Dec. 1, 2026", %w[h-1]], ["Wednesday, Dec. 2, 2026", %w[h-2]],
                  ["Thursday, Dec. 3, 2026", house.drop(2).first(shown - 2).map { |h| h["meeting_id"] }]],
                 house_view["days"].map { |d| [d["day"], d["hearings"].map { |h| h["meeting_id"] }] }
    assert_equal 2, house_view["more"]
    assert_equal [["Wednesday, Dec. 2, 2026", %w[s-1]]],
                 senate_view["days"].map { |d| [d["day"], d["hearings"].map { |h| h["meeting_id"] }] }
    assert_equal 0, senate_view["more"]
    assert_nil Yan.board_hearings(Yan.hearings([canceled], {}, NOW)["week"])
    assert_nil Yan.board_hearings([])
  end

  def test_board_shows_them_after_the_floor_screen_with_text_escaped
    odd = hearing("h-1", "house", "2026-12-01T10:00:00", title: "Hearing on #{ODD}", building: ODD, room: "2128",
                  committees: [{ "committee_id" => "HSZZ01", "name" => "Subcommittee on #{ODD}" }],
                  witnesses: [{ "name" => "Ms. #{ODD}", "organization" => ODD, "position" => "Director" }],
                  video_url: "https://www.youtube.com/watch?v=a")
    later = (2..Yan::BOARD_HEARINGS_SHOWN + 1).map { |n| hearing("h-#{n}", "house", "2026-12-03T14:00:00", title: "Hearing #{n}") }
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", committees: [CommitteesTest::COMMITTEE],
                       hearings: [odd, *later])
    html = built.fetch("/board/index.html")
    assert_equal %w[today votes floor hearings], html.scan(/data-screen="([^"]+)"/).flatten.first(4)
    screen = html[%r{<section class="board-screen" data-screen="hearings".*?</section>}m]
    assert_includes screen, '<h2 id="b-hearings-h" class="board-h">Committee hearings</h2>'
    house, senate = screen.split('<h3 class="board-sub">Senate</h3>')
    assert_equal ["Tuesday, Dec. 1, 2026", "Thursday, Dec. 3, 2026"],
                 house.scan(%r{<h4 class="kicker muted nums board-day" data-trim-day>([^<]+)</h4>}).flatten
    # The column's count for board.js to recount if it drops hearings to fit
    # the screen: the week's, listed and more. A chamber with none has no count.
    assert_includes house, %(<div class="board-floor" data-trim="#{Yan::BOARD_HEARINGS_SHOWN + 1}">)
    assert_includes house, '<p class="small muted nums" data-trim-more="this week">And 1 more this week.</p>'
    refute_includes senate, "data-trim"
    assert_includes house, %(<a class="link" href="https://www.congress.gov/event/h-1">Hearing on #{ESC}</a>)
    assert_includes house, %(<a class="link" href="/committees/HSZZ/#HSZZ01">Subcommittee on #{ESC}</a>)
    # Each column is headed by its chamber, so a line's kicker is its time.
    assert_includes house, '<span class="kicker muted nums">10 a.m. ET</span>'
    assert_equal Yan::BOARD_HEARINGS_SHOWN, house.scan('class="hearing-item"').size
    assert_includes house, "And 1 more this week."
    # No room, video link or witnesses on the wall display.
    refute_includes screen, "2128"
    refute_includes screen, "youtube"
    refute_includes screen, "witness"
    refute_includes screen, ODD
    assert_includes senate, "No open hearings listed this week."
    # /keep-up/ shows the screen's card, after the floor screen's, with its picture.
    keep = built.fetch("/keep-up/index.html")
    assert_equal %w[today votes floor hearings], keep.scan(%r{<dt><a href="/board/\?screen=(\w+)">}).flatten.first(4)
    assert_includes keep, 'src="/assets/img/board/hearings.webp"'
    assert File.exist?(File.join(SiteBuild::SOURCE, "assets/img/board/hearings.webp"))
    # The schedule's hearings section links the screen.
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, '<a class="link" href="/board/?screen=hearings">status board</a>'
  end

  # Every hearing this week canceled: /schedule/ lists them, but there's no board screen to link.
  def test_no_board_link_when_every_hearing_is_canceled
    canceled = hearing("h-1", "house", "2026-12-01T10:00:00", meeting_status: "canceled")
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       time: "2026-12-01 12:00:00 -0500", hearings: [canceled])
    schedule = built.fetch("/schedule/index.html")[%r{<section class="section" id="hearings".*?</section>}m]
    assert_includes schedule, "Canceled"
    refute_includes schedule, "screen=hearings"
    refute_includes built.fetch("/board/index.html"), 'data-screen="hearings"'
  end
end

class SenateActionsTest < Minitest::Test
  include SiteBuild

  ODD = %q(A bill to name the "Ss" <ss> O'Ess & Co Post Office)

  def action(label, date, method: "unanimous_consent", vote_id: nil, title: "A title")
    number = label.split.last
    { "action_id" => "119-s-#{number}:#{date}:passed", "action_date" => date, "congress" => 119,
      "bill_type" => "s", "bill_number" => number, "measure_label" => label, "title" => title, "kind" => "passed",
      "method" => method, "action_text" => "Passed Senate without amendment by Unanimous Consent.",
      "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/senate-bill/#{number}",
      "floor_log_url" => "https://www.senate.gov/legislative/LIS/floor_activity/x.xml", "vote_id" => vote_id }
  end

  # Newest first, as the export lists them.
  ACTIONS = [["S. 4", "2026-12-02"], ["S. 3", "2026-12-02"], ["S. 2", "2026-12-01"], ["S. 1", "2026-11-30"],
             ["S. 9", "2026-11-19"]].freeze

  def test_actions_by_day_with_the_latest_days_recent
    view = Yan.senate_actions(ACTIONS.map { |l, d| action(l, d) }, {})
    assert_equal [["2026-12-02", ["S. 4", "S. 3"]], ["2026-12-01", ["S. 2"]], ["2026-11-30", ["S. 1"]],
                  ["2026-11-19", ["S. 9"]]],
                 view["days"].map { |d| [d["date"], d["actions"].map { |a| a["measure_label"] }] }
    assert_equal %w[2026-12-02 2026-12-01 2026-11-30], view["recent"].map { |d| d["date"] }
    assert_equal [5, "2026-11-19"], [view["count"], view["since"]]
    assert_equal "Unanimous consent", view["days"].first["actions"].first["method_label"]
    # Before the pipeline first exports the log.
    assert_equal({ "days" => [], "recent" => [], "count" => 0, "since" => nil }, Yan.senate_actions(nil, {}))
  end

  def test_a_measure_with_a_roll_call_links_its_vote_page
    votes = { "h119-1-0001" => { "url" => "/votes/119/house/1/1/" } }
    view = Yan.senate_actions([action("S. 1", "2026-12-02", vote_id: "h119-1-0001"),
                               action("S. 2", "2026-12-02", vote_id: "h119-1-0099")], votes)
    assert_equal ["/votes/119/house/1/1/", nil], view["days"].first["actions"].map { |a| a["vote_url"] }
  end

  def test_page_activity_and_vote_path_show_the_actions_and_escape_titles
    doc = EscapingTest::DOC.merge("path" => { "track" => "law", "steps" => [
      { "key" => "passed_senate", "label" => "Passed Senate", "date" => "2026-12-02", "status" => "done",
        "current" => false, "anchor" => "second-chamber", "method" => "unanimous_consent" }
    ] })
    actions = [action("S. 7", "2026-12-02", title: ODD, vote_id: "h119-1-0001"),
               action("S. 8", "2026-12-01", method: "voice_vote")]
    vote = EscapingTest::VOTE.merge("measure_label" => "H.R. 1")
    built = build_site([EscapingTest::MEMBER], [[vote, doc]], senate_actions: actions)
    page = without_footer(built.fetch("/votes/senate-no-roll-call/index.html"))
    assert_includes page, "2 measures since Dec. 1, 2026."
    assert_includes page, "&quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co"
    refute_includes page, "<ss>"
    assert_includes page, %(<a class="link" href="/votes/119/house/1/1/">Latest roll call on S. 7</a>)
    assert_includes page, "S. 8 · Voice vote"
    activity = built.fetch("/activity/index.html")
    assert_includes activity, 'id="senate-no-roll-call"'
    assert_includes activity, %(<a class="link" href="/votes/senate-no-roll-call/">All 2 since Dec. 1, 2026</a>)
    assert_includes built.fetch("/votes/index.html"), 'href="/votes/senate-no-roll-call/"'
    vote_page = built.fetch("/votes/119/house/1/1/index.html")
    assert_includes vote_page, %(By <a class="link" href="/how/dictionary/#unanimous_consent">unanimous consent</a>, no roll call)
  end

  def confirmation_day(date, nominations, nominees, military_nominations, military_nominees)
    { "date" => date, "congress" => 119, "nominations" => nominations, "nominees" => nominees,
      "military_nominations" => military_nominations, "military_nominees" => military_nominees,
      "floor_log_url" => "https://www.senate.gov/legislative/LIS/floor_activity/#{date}.xml" }
  end

  def test_voice_confirmations_total_the_days_with_comma_labels
    view = Yan.voice_confirmations([confirmation_day("2026-12-19", 148, 5210, 147, 5209),
                                    confirmation_day("2026-11-10", 177, 18_569, 170, 18_545)])
    assert_equal %w[2026-12-19 2026-11-10], view["days"].map { |d| d["date"] }
    assert_equal "5,210", view["days"].first["nominees_label"]
    assert_equal({ "nominations" => 325, "nominees" => 23_779, "military_nominations" => 317,
                   "military_nominees" => 23_754, "nominations_label" => "325", "nominees_label" => "23,779",
                   "military_nominations_label" => "317", "military_nominees_label" => "23,754" }, view["totals"])
    assert_equal "2026-11-10", view["since"]
    # Before the pipeline first exports the log.
    assert_equal [[], nil, 0], Yan.voice_confirmations(nil).values_at("days", "since").push(
      Yan.voice_confirmations(nil)["totals"]["nominations"])
  end

  def test_page_shows_the_voice_confirmations_by_day
    days = [confirmation_day("2026-12-19", 148, 5210, 147, 5209), confirmation_day("2026-01-06", 1, 1, 0, 0)]
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], voice_confirmations: days)
    page = without_footer(built.fetch("/votes/senate-no-roll-call/index.html"))
    assert_includes page, "149 nominations naming 5,211 people since Jan. 6, 2026; 147 of the nominations, naming 5,209 people, were military."
    assert_includes page, %(<a class="link" href="https://www.senate.gov/legislative/LIS/floor_activity/2026-12-19.xml">Dec. 19, 2026</a>)
    assert_includes page, %(<td class="r">148</td><td class="r">147</td><td class="r">5,210</td><td class="r">5,209</td>)
    # With no log yet, the section says so.
    empty = without_footer(build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
                             .fetch("/votes/senate-no-roll-call/index.html"))
    assert_includes empty[/nominations-h.*/m], %(<p class="empty">None listed yet.</p>)
  end

  def test_board_today_lists_the_senate_actions_of_the_build_date_only
    days = Yan.senate_actions(ACTIONS.map { |l, d| action(l, d) }, {})["days"]
    today = Yan.board_today([], [], [], Time.new(2026, 12, 2, 18, 0, 0, "-05:00"), days)
    house, senate = today["chambers"]
    assert_equal [], house["senate_actions"]
    assert_equal ["S. 4", "S. 3"], senate["senate_actions"].map { |a| a["measure_label"] }
    assert_equal [], Yan.board_today([], [], [], Time.new(2026, 12, 3, 9, 0, 0, "-05:00"), days)["chambers"][1]["senate_actions"]
  end

  def test_board_today_screen_shows_the_first_three_without_links
    actions = %w[1 2 3 4].map { |n| action("S. #{n}", "2026-12-02", title: n == "1" ? ODD : "Title #{n}") }
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], senate_actions: actions,
                       time: Time.new(2026, 12, 2, 18, 0, 0, "-05:00"))
    board = built.fetch("/board/index.html")
    today = board[%r{data-screen="today".*?</section>}m]
    senate = today.split('<h3 class="board-sub">Senate</h3>').last
    assert_includes senate, "Passed without a roll call: 4</p>"
    assert_equal ["A bill to name the &quot;Ss&quot; &lt;ss&gt; O&#39;Ess &amp; Co Post Office", "Title 2", "Title 3"],
                 senate.scan(%r{<span class="t">(.*?)</span>}).flatten
    assert_includes senate, "And 1 more."
    refute_includes senate, "floor_activity"
    assert_includes today, "bills and resolutions the Senate passed by unanimous consent or voice vote are from its daily floor log"
  end

  def test_path_steps_pass_only_known_methods
    steps = [{ "label" => "Passed Senate", "status" => "done", "method" => "voice_vote" },
             { "label" => "Passed House", "status" => "done", "method" => "<b>" }]
    assert_equal ["voice_vote", nil], Yan.bill_path_view({ "steps" => steps }).map { |s| s["method"] }
  end

  def test_no_log_yet_leaves_the_sections_out
    built = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]])
    refute_includes built.fetch("/activity/index.html"), 'id="senate-no-roll-call"'
    refute_includes built.fetch("/votes/index.html"), 'href="/votes/senate-no-roll-call/"'
    assert_includes built.fetch("/votes/senate-no-roll-call/index.html"), "None listed yet."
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
    assert_includes built.fetch("/index.html")[%r{<footer.*</footer>}m], '<a href="/supreme-court/">Supreme Court arguments</a>'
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
