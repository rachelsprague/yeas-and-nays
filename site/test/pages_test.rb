# Checks of built pages that depend on hand-kept data files: /corrections/
# (_data/corrections.yml), /whats-new/ and the /how/ hub's "New explainers"
# (_data/whats_new/), /notes/ and the home page's notes (_data/notes.yml),
# and /keep-up/ (_data/board_screenshots.yml, and the Senate card that shows
# when the export has a Senate breakdown). Run with `make pagetest`. Builds a
# temporary copy of the site, so each case's data files can differ from the
# committed ones: one build without the screenshot date file, one with it, one
# with no What's new entries or notes, one whose entries link no explainer,
# one from an export without the caucus counts or policy_area_introduced.json
# and one with the caucuses never on opposite sides, once per run (about three
# minutes). Every build reads a copy of data/out with
# each caucus's Yeas and Nays filled in where the export doesn't have them
# yet, for /votes/parties/, a trends.json summed from those votes if the
# export has none yet (or its margin counts, if it has no margins yet), for
# /trends/, and likewise a policy_area_introduced.json from their policy
# areas, for /policy-areas/. SiteNotesTest at the end checks
# _plugins/notes.rb's entry checks directly.

require "minitest/autorun"
require "jekyll"
require "tmpdir"
require "fileutils"
require "cgi"
require "json"

class PagesTest < Minitest::Test
  SITE = File.expand_path("..", __dir__)
  DATA_OUT = File.expand_path("../data/out", SITE)

  # data/out, with each caucus's Yeas and Nays on every vote that doesn't have
  # them yet (before the first data run that exports them): the Democratic
  # caucus casting all the Yeas and the Republican caucus all the Nays, so
  # /votes/parties/ has bars to check. Real counts are left as they are.
  def self.data_with_caucus_counts
    dir = Dir.mktmpdir("yan-pages-data")
    Minitest.after_run { FileUtils.remove_entry(dir) }
    FileUtils.cp_r(File.join(DATA_OUT, "."), dir)
    path = File.join(dir, "votes.json")
    doc = JSON.parse(File.read(path))
    doc["votes"].each do |v|
      next if v.key?("d_caucus_yeas")

      v.merge!("d_caucus_yeas" => v["yea_count"].to_i, "d_caucus_nays" => 0,
               "r_caucus_yeas" => 0, "r_caucus_nays" => v["nay_count"].to_i)
    end
    File.write(path, JSON.generate(doc))
    write_trends(dir, doc["votes"])
    write_policy_area_introduced(dir, doc["votes"])
    write_two_colleague_agreement(dir)
    # No next sittings, so the live floor data writes no notes beside the
    # fixtures below (GeneratedNotesTest covers those notes).
    schedule_path = File.join(dir, "floor_schedule.json")
    if File.exist?(schedule_path)
      schedule = JSON.parse(File.read(schedule_path))
      schedule["floor_status"] = %w[house senate].to_h do |c|
        [c, { "convened_at" => nil, "next_convene_at" => nil, "next_convene_pro_forma" => nil }]
      end
      File.write(schedule_path, JSON.generate(schedule))
    end
    dir
  end

  # trends.json, if the export doesn't have it yet (before the first data run
  # that writes it), summed from the votes above in the shape the
  # vote_trends_monthly mart exports, so /trends/ has charts to check.
  def self.write_trends(dir, votes)
    path = File.join(dir, "trends.json")
    return write_trend_margins(path, votes) if File.exist?(path)

    side = ->(yeas, nays) { yeas > nays ? :yea : (nays > yeas ? :nay : nil) }
    months = votes.group_by { |v| [v["congress"].to_i, v["chamber"], "#{v["vote_date"][0, 7]}-01"] }.map do |(congress, chamber, month), vs|
      sides = vs.map { |v| [side.(v["d_caucus_yeas"], v["d_caucus_nays"]), side.(v["r_caucus_yeas"], v["r_caucus_nays"])] }
      both = sides.select { |d, r| d && r }
      { "congress" => congress, "chamber" => chamber, "month" => month, "roll_calls" => vs.size,
        "both_majorities_votes" => both.size, "majorities_opposed_votes" => both.count { |d, r| d != r },
        "majorities_agreed_votes" => both.count { |d, r| d == r },
        "member_positions" => vs.sum { |v| %w[yea_count nay_count present_count not_voting_count].sum { |k| v[k].to_i } },
        "not_voting_positions" => vs.sum { |v| v["not_voting_count"].to_i } }
    end
    File.write(path, JSON.generate("months" => months))
    write_trend_margins(path, votes)
  end

  # trends.json's margin counts, if the export doesn't have them yet, from each
  # vote's yeas_needed as votes.members_to_change_result works them out.
  def self.write_trend_margins(path, votes)
    doc = JSON.parse(File.read(path))
    return if doc["months"].all? { |m| m.key?("margin_votes") }

    ranges = { "margin_1_votes" => 1..1, "margin_2_5_votes" => 2..5, "margin_6_10_votes" => 6..10,
               "margin_11_25_votes" => 11..25, "margin_over_25_votes" => 26.. }
    margins = votes.filter_map do |v|
      next unless v["yeas_needed"] && !v["carried"].nil?

      k = if v["tie_breaker_by"] then 1
          elsif v["carried"] then v["yea_count"] - v["yeas_needed"] + 1
          else v["yeas_needed"] - v["yea_count"]
          end
      [[v["congress"].to_i, v["chamber"], "#{v["vote_date"][0, 7]}-01"], k]
    end.group_by(&:first).transform_values { |ks| ks.map(&:last) }
    doc["months"].each do |m|
      ks = margins.fetch([m["congress"], m["chamber"], m["month"]], [])
      m["margin_votes"] = ks.size
      ranges.each { |key, range| m[key] = ks.count { |k| range.cover?(k) } }
    end
    File.write(path, JSON.generate(doc))
  end

  # policy_area_introduced.json, if the export doesn't have it yet (before the
  # first data run that writes it), in the shape the policy_area_introduced mart
  # exports: each area of the votes above, with ten times its measures
  # introduced, and a "Not yet assigned" row with no roll calls.
  def self.write_policy_area_introduced(dir, votes)
    path = File.join(dir, "policy_area_introduced.json")
    return if File.exist?(path)

    measures = votes.select { |v| v["policy_area"] && v["bill_type"] }.group_by { |v| v["policy_area"] }
                    .transform_values { |vs| vs.map { |v| [v["bill_type"], v["bill_number"]] }.uniq.size }
    areas = measures.map do |area, n|
      { "area" => area, "area_kind" => "policy_area", "introduced" => 10 * n, "with_roll_call" => n, "with_roll_call_pct" => 10.0 }
    end
    areas << { "area" => "Not yet assigned", "area_kind" => "unassigned", "introduced" => 7, "with_roll_call" => 0, "with_roll_call_pct" => 0.0 }
    areas.sort_by! { |a| [a["area_kind"] == "unassigned" ? 1 : 0, -a["introduced"], a["area"]] }
    introduced = areas.sum { |a| a["introduced"] }
    with = areas.sum { |a| a["with_roll_call"] }
    File.write(path, JSON.generate("congresses" => [{
      "congress" => 119, "as_of_date" => "2026-12-20", "introduced" => introduced, "with_roll_call" => with,
      "with_roll_call_pct" => (100.0 * with / introduced).round(1), "areas" => areas
    }]))
  end

  # The export's senators each have one same-state colleague at a time, so no
  # member file shows the plural heading of the agreement section. Gives the
  # second member file (by name) with agreement rows one more colleague, so the
  # build has one member of each kind. See agreement_member_files.
  def self.write_two_colleague_agreement(dir)
    files = agreement_member_files(dir)
    return if files.size < 2

    doc = JSON.parse(File.read(files[1]))
    group = doc["agreement"].first
    taken = group["colleagues"].map { |c| c["bioguide_id"] } << doc["bioguide_id"]
    extra = JSON.parse(File.read(File.join(dir, "members.json")))["members"]
                .map { |m| m["bioguide_id"] }.find { |id| id && !taken.include?(id) }
    group["colleagues"] << group["colleagues"].first.merge("bioguide_id" => extra)
    File.write(files[1], JSON.generate(doc))
  end

  # The member files in a data directory that have agreement rows, by name.
  def self.agreement_member_files(dir)
    Dir.glob(File.join(dir, "members", "*.json")).sort.select { |f| JSON.parse(File.read(f))["agreement"].to_a.any? }
  end
  DATA = data_with_caucus_counts

  # A copy of DATA for a build that needs a different export, with the block
  # given the copy's votes to change in place. Each chamber keeps only its
  # newest VARIANT_VOTES roll calls: a vote page is built per roll call, so
  # these extra builds would otherwise each take as long as a full one.
  VARIANT_VOTES = 40

  def self.data_variant(prefix)
    dir = Dir.mktmpdir(prefix)
    Minitest.after_run { FileUtils.remove_entry(dir) }
    FileUtils.cp_r(File.join(DATA, "."), dir)
    path = File.join(dir, "votes.json")
    doc = JSON.parse(File.read(path))
    doc["votes"] = doc["votes"].group_by { |v| v["chamber"] }.values.flat_map do |vs|
      vs.sort_by { |v| [v["vote_date"], v["roll_number"].to_i] }.last(VARIANT_VOTES)
    end
    yield doc["votes"], dir
    File.write(path, JSON.generate(doc))
    dir
  end

  # An export from before the first data run that writes each caucus's Yeas
  # and Nays, or the policy_area_introduced.json counts: neither is there.
  DATA_WITHOUT_NEW_EXPORTS = data_variant("yan-pages-data-bare") do |votes, dir|
    votes.each { |v| v.delete_if { |k, _| k.match?(/\A[dr]_caucus_/) } }
    FileUtils.rm_f(File.join(dir, "policy_area_introduced.json"))
  end

  # Both caucuses voting Yea on every roll call: each has a majority position
  # on every vote, and never on the side opposite the other's. Only the caucus
  # counts change (trends.json is summed again from them), so it suits
  # /votes/parties/ and /trends/, not vote pages (yea_count stays as it was).
  # It's also the day a new Congress begins: meta.json names the next Congress,
  # which has no roll call yet, for the home page's session line.
  DATA_WITH_NO_OPPOSITE_SIDES = data_variant("yan-pages-data-same-side") do |votes, dir|
    votes.each do |v|
      v.merge!("d_caucus_yeas" => 1, "d_caucus_nays" => 0, "r_caucus_yeas" => 1, "r_caucus_nays" => 0)
    end
    FileUtils.rm_f(File.join(dir, "trends.json"))
    write_trends(dir, votes)
    meta_path = File.join(dir, "meta.json")
    meta = JSON.parse(File.read(meta_path))
    meta["congress"] = votes.map { |v| v["congress"].to_i }.max + 1
    File.write(meta_path, JSON.generate(meta))
  end

  # Entries as _data/corrections.yml holds them, deliberately out of order.
  CORRECTIONS = <<~YAML.freeze
    - date: 2026-11-02
      page: How missed votes work
      url: /how/missed-votes/
      change: The page named the wrong clause. It now names clause 1.
    - date: 2026-11-20
      page: The voting page
      change: A date was off by one day. It is fixed.
  YAML

  # Files as _data/whats_new/ holds them, by file name: four explainers (the
  # /how/ hub shows the newest three) and two other pages that went live the
  # same day, so their order field places them (the file names alone would
  # put them the other way round).
  WHATS_NEW = {
    "a-oldest" => <<~YAML,
      date: 2026-11-01
      title: Oldest explainer
      text: The oldest one.
      href: /how/voting/
      cta: Read it
    YAML
    "b-another-page" => <<~YAML,
      date: 2026-11-20
      order: 1
      title: Another page that day
      text: Not an explainer either.
      href: /schedule/
      cta: See the page
    YAML
    "c-list-page" => <<~YAML,
      date: 2026-11-20
      order: 2
      title: A list page
      text: Not an explainer.
      href: /votes/laws/
      cta: See the list
    YAML
    "d-second" => <<~YAML,
      date: 2026-11-10
      title: Second explainer
      text: The second one.
      href: /how/bills/
      cta: Read it
    YAML
    "e-third" => <<~YAML,
      date: 2026-11-15
      title: Third explainer
      text: The third one.
      href: /how/leaders/
      cta: Read it
    YAML
    "f-newest" => <<~YAML
      date: 2026-11-18
      title: Newest explainer
      text: The newest one.
      href: /how/caucuses/
      cta: Read the explainer
    YAML
  }.freeze

  # The folder with every entry removed: only its README is left.
  WHATS_NEW_EMPTY = {}.freeze

  # Entries, but none under /how/ (the hub itself isn't an explainer).
  WHATS_NEW_NO_EXPLAINERS = {
    "list-page" => <<~YAML,
      date: 2026-11-20
      title: A list page
      text: Not an explainer.
      href: /votes/laws/
      cta: See the list
    YAML
    "hub" => <<~YAML
      date: 2026-11-21
      title: The hub
      text: Not an explainer either.
      href: /how/
      cta: See the hub
    YAML
  }.freeze

  # The date file as scripts/board_screenshots.py writes it.
  SHOTS_DATE = "taken: 2026-12-07\n".freeze

  # Notes as _data/notes.yml holds them, dated around the build day: two
  # current (one for both chambers, one for the Senate) and one past, out of
  # order. Days apart, so a build just after midnight still splits them alike.
  # The Senate one has the pro forma link the notes from floor data carry.
  TODAY = Date.today
  NOTES = <<~YAML.freeze
    - date: #{TODAY - 30}
      until: #{TODAY - 5}
      chamber: house
      text: A past note.
      source: Office of the Clerk
      url: https://clerk.house.gov/
    - date: #{TODAY - 10}
      until: #{TODAY + 5}
      text: An older current note.
      source: U.S. Senate
      url: https://www.senate.gov/
    - date: #{TODAY - 2}
      until: #{TODAY + 10}
      chamber: senate
      text: A newer current note.
      source: Senate floor schedule
      url: https://www.senate.gov/legislative/schedule/floor_schedule.htm
      more_url: /how/when-congress-meets/#pro-forma
  YAML

  # The file with every note removed, as committed: only its comments are left.
  NOTES_EMPTY = "# Short notices.\n".freeze

  class << self
    attr_reader :built, :built_with_shots, :built_with_no_news, :built_with_no_explainers,
                :built_without_new_exports, :built_with_no_opposite_sides

    # Builds a temporary copy of the site. With a screenshots date, the copy
    # has _data/board_screenshots.yml; without, it has none (the screenshots
    # haven't been taken).
    def build(shots_date: nil, whats_new: WHATS_NEW, notes: NOTES, data: DATA)
      source = Dir.mktmpdir("yan-pages-source")
      built = Dir.mktmpdir("yan-pages-built")
      Minitest.after_run { [source, built].each { |d| FileUtils.remove_entry(d) } }
      FileUtils.cp_r(Dir.children(SITE).reject { |n| %w[node_modules _site .jekyll-cache .bundle vendor].include?(n) }
                        .map { |n| File.join(SITE, n) }, source)
      # assets/brand is a relative symlink to the repo's brand/, dangling in the copy.
      FileUtils.rm_f(File.join(source, "assets", "brand"))
      File.write(File.join(source, "_data", "corrections.yml"), CORRECTIONS)
      news_dir = File.join(source, "_data", "whats_new")
      Dir.glob(File.join(news_dir, "*.yml")).each { |f| File.delete(f) }
      whats_new.each { |name, yaml| File.write(File.join(news_dir, "#{name}.yml"), yaml) }
      File.write(File.join(source, "_data", "notes.yml"), notes)
      shots_file = File.join(source, "_data", "board_screenshots.yml")
      shots_date ? File.write(shots_file, shots_date) : FileUtils.rm_f(shots_file)
      Jekyll.logger.log_level = :error
      config = Jekyll.configuration("source" => source, "destination" => built, "quiet" => true,
                                    "yan_data" => data)
      Jekyll::Site.new(config).process
      built
    end
  end

  @built = build
  @built_with_shots = build(shots_date: SHOTS_DATE)
  @built_with_no_news = build(whats_new: WHATS_NEW_EMPTY, notes: NOTES_EMPTY)
  @built_with_no_explainers = build(whats_new: WHATS_NEW_NO_EXPLAINERS)
  @built_without_new_exports = build(data: DATA_WITHOUT_NEW_EXPORTS)
  @built_with_no_opposite_sides = build(data: DATA_WITH_NO_OPPOSITE_SIDES)

  def built_page(rel, built: self.class.built)
    File.read(File.join(built, rel, "index.html"))
  end

  def test_corrections_list_the_sites_own_errors_newest_first
    html = built_page("corrections")
    site_section = html[%r{<section id="site">.*?</section>}m]
    refute_nil site_section
    items = site_section.scan(%r{<li>(.*?)</li>}m).flatten
    assert_equal 2, items.size
    assert_includes items[0], "The voting page"
    assert_includes items[1], "How missed votes work"
    refute_includes site_section, "No errors have been corrected so far"
  end

  def test_a_correction_links_its_page_only_when_it_has_a_url
    items = built_page("corrections")[%r{<section id="site">.*?</section>}m].scan(%r{<li>(.*?)</li>}m).flatten
    assert_includes items[1], %(<a href="/how/missed-votes/">How missed votes work</a>)
    refute_includes items[0], "<a "
    assert_includes items[0], "The voting page. A date was off by one day."
  end

  def test_whats_new_lists_every_entry_newest_first
    items = built_page("whats-new")[%r{<ul class="hub-list news-list">.*?</ul>}m].scan(%r{<li>(.*?)</li>}m).flatten
    # The two from Nov. 20 by their order, highest first.
    assert_equal ["A list page", "Another page that day", "Newest explainer", "Third explainer", "Second explainer",
                  "Oldest explainer"],
                 items.map { |i| i[%r{<strong>(.*?)</strong>}, 1] }
    assert_includes items[2], "Nov. 18, 2026"
    assert_includes items[2], "<p>The newest one.</p>"
    assert_includes items[2], %(<a href="/how/caucuses/">Read the explainer</a>)
  end

  def test_how_hub_shows_the_three_newest_explainer_entries
    section = built_page("how")[%r{<section id="new">.*?</section>}m]
    refute_nil section
    titles = section.scan(%r{<strong>(.*?)</strong>}).flatten
    assert_equal ["Newest explainer", "Third explainer", "Second explainer"], titles
    assert_includes section, %(<a href="/whats-new/">)
  end

  def test_whats_new_with_no_entries_says_so
    html = built_page("whats-new", built: self.class.built_with_no_news)
    assert_includes html, "Nothing has been listed yet."
    refute_includes html, "news-list"
  end

  # No entries, or none that link an explainer: the hub leaves the section out.
  def test_how_hub_has_no_new_section_without_explainer_entries
    [self.class.built_with_no_news, self.class.built_with_no_explainers].each do |built|
      html = built_page("how", built: built)
      refute_includes html, 'id="new"'
      refute_includes html, "New explainers"
      assert_includes html, '<section id="procedure">'
    end
    # The entries are there, on the What's new page.
    assert_includes built_page("whats-new", built: self.class.built_with_no_explainers), "<strong>The hub</strong>"
  end

  def test_footer_links_whats_new
    assert_includes built_page("corrections")[%r{<footer.*</footer>}m], %(<a href="/whats-new/">What's new</a>)
  end

  def note_items(html, section)
    part = html[%r{<section id="#{section}".*?</section>}m]
    refute_nil part, "no ##{section} section"
    part.scan(%r{<li>(.*?)</li>}m).flatten
  end

  def test_notes_page_splits_current_and_past_newest_first
    html = built_page("notes")
    current = note_items(html, "current")
    assert_equal ["A newer current note.", "An older current note."],
                 current.map { |i| i[%r{<p>(.*?)</p>}, 1].sub(/ <a .*/, "") }
    past = note_items(html, "past")
    assert_equal ["A past note."], past.map { |i| i[%r{<p>(.*?)</p>}, 1] }
    refute_includes html, "There are no current notes."
  end

  def test_a_note_shows_its_date_chamber_and_source
    current = note_items(built_page("notes"), "current")
    assert_includes current[0], Yan::Filters.ap_date(TODAY - 2) + " · Senate"
    assert_includes current[0],
                    %(Source: <a href="https://www.senate.gov/legislative/schedule/floor_schedule.htm">Senate floor schedule</a>)
    # The pro forma link, as on the notes written from floor data.
    assert_includes current[0], %(<a href="/how/when-congress-meets/#pro-forma">What's a pro forma session?</a>)
    refute_includes current[1], "pro forma"
    # A note for both chambers names neither.
    refute_includes current[1], " · "
    assert_includes current[1], Yan::Filters.ap_date(TODAY - 10)
  end

  def test_home_says_what_the_site_is_before_the_session_line
    html = built_page("")
    about = html[%r{<p class="wrap home-about">.*?</p>}m]
    refute_nil about
    assert_includes about, "publishes every recorded vote in the U.S. House and Senate"
    assert_includes about, %(<a href="/how/">How it works</a>)
    assert_operator html.index("home-about"), :<, html.index("session-line")
  end

  # The Congress and session both come from the newest vote, so from the switch to a
  # new Congress until its first roll call the line can't read "120th Congress, 2nd Session".
  def test_home_session_line_names_the_newest_votes_congress_and_session
    votes = JSON.parse(File.read(File.join(DATA_WITH_NO_OPPOSITE_SIDES, "votes.json")))["votes"]
    newest = votes.first
    meta = JSON.parse(File.read(File.join(DATA_WITH_NO_OPPOSITE_SIDES, "meta.json")))
    assert_operator meta["congress"], :>, newest["congress"].to_i
    line = built_page("", built: self.class.built_with_no_opposite_sides)[%r{<div class="wrap session-line.*?</div>}m]
    filters = Object.new.extend(Yan::Filters)
    assert_includes line, "<span>#{filters.ordinal(newest["congress"])} Congress, " \
                          "#{filters.ordinal(newest["session"])} Session</span>"
  end

  def test_home_shows_current_notes_filtered_by_chamber
    band = built_page("")[%r{<section class="note-band".*?</section>}m]
    refute_nil band
    lines = band.scan(%r{<p class="note-line small"[^>]*>.*?</p>}m)
    assert_equal 2, lines.size
    assert_includes lines[0], 'data-row data-chamber="senate"'
    assert_includes lines[0], "A newer current note."
    assert_includes lines[0], %(<a href="/how/when-congress-meets/#pro-forma">What's a pro forma session?</a>)
    # For both chambers: no data-row, so the chamber tabs never hide it.
    refute_includes lines[1], "data-row"
    assert_includes lines[1], %(<a href="https://www.senate.gov/">Source: U.S. Senate</a>)
    refute_includes band, "A past note."
  end

  def test_board_today_screen_lists_current_notes_as_a_trimmable_group
    today = built_page("board")[%r{<section class="board-screen" data-screen="today".*?</section>}m]
    refute_nil today
    notes = today[%r{<div class="board-notes">.*?</div>}m]
    refute_nil notes
    assert_includes notes, 'data-trim="2"'
    items = notes.scan(%r{<li class="board-note small">(.*?)</li>}m).flatten
    assert_equal 2, items.size
    # Newest first, as on the home page; a chamber's note names it, a note for both doesn't.
    assert_includes items[0], "A newer current note."
    assert_includes items[0], "Senate"
    assert_includes items[0], "Source: Senate floor schedule"
    assert_includes items[1], "An older current note."
    refute_includes items[1], "kicker"
    refute_includes notes, "A past note."
    # The count line board.js recounts, hidden until it drops one.
    assert_includes notes, "<p class=\"small muted nums\" data-trim-more hidden></p>"
    # Above the chambers' columns.
    assert_operator today.index("board-notes"), :<, today.index("board-cols")
  end

  def test_board_today_screen_leaves_notes_out_when_there_are_none
    html = built_page("board", built: self.class.built_with_no_news)
    refute_includes html, "board-notes"
  end

  def test_with_no_notes_the_page_says_so_and_home_leaves_the_band_out
    html = built_page("notes", built: self.class.built_with_no_news)
    assert_includes html, "There are no current notes."
    refute_includes html, 'id="past"'
    refute_includes built_page("", built: self.class.built_with_no_news), "note-band"
  end

  # The footer leaves the notes out; About links them in its Bluesky entry.
  def test_about_links_notes
    assert_includes built_page("about").sub(%r{<footer.*</footer>}m, ""), %(<a href="/notes/">note</a>)
  end

  def test_keep_up_without_a_screenshot_date_has_cards_and_no_images
    html = built_page("keep-up")
    refute_includes html, "Pictures of each screen, taken"
    refute_includes html, 'class="board-shot"'
    assert_includes html, 'class="shot-card"'
    assert_includes html, 'href="/board/?screen=today"'
  end

  def test_keep_up_with_a_screenshot_date_has_the_taken_line_and_an_image_per_card
    html = built_page("keep-up", built: self.class.built_with_shots)
    assert_includes html, "Pictures of each screen, taken Dec. 7, 2026."
    cards = html.scan('class="shot-card"').size
    images = html.scan(%r{<img class="board-shot" src="/assets/img/board/[a-z]+\.webp"}).size
    assert_operator cards, :>, 0
    assert_equal cards, images, "every screen card should have its picture when the date file exists"
  end

  # An img src that points at a missing file would show a broken picture, so
  # each one must be a file in the site's assets.
  def test_keep_up_screenshots_exist_as_files
    html = built_page("keep-up", built: self.class.built_with_shots)
    srcs = html.scan(%r{<img class="board-shot" src="(/assets/img/board/[a-z]+\.webp)"}).flatten
    refute_empty srcs
    srcs.each { |src| assert File.file?(File.join(SITE, src)), "#{src} is missing under site/assets/img/board/" }
  end

  # A picture with a dark version offers it to browsers that ask for dark; one
  # without (a screen added since the last picture run) leaves the source out,
  # so dark-mode readers get the light picture, not a broken one.
  def test_keep_up_dark_versions_are_offered_exactly_when_the_file_exists
    html = built_page("keep-up", built: self.class.built_with_shots)
    light = html.scan(%r{<img class="board-shot" src="(/assets/img/board/[a-z]+)\.webp"}).flatten
    dark = html.scan(%r{<source srcset="(/assets/img/board/[a-z]+-dark\.webp)" media="\(prefers-color-scheme: dark\)">}).flatten
    refute_empty light
    expected = light.map { |s| "#{s}-dark.webp" }.select { |s| File.file?(File.join(SITE, s)) }
    assert_equal expected, dark
  end

  def test_keep_up_has_a_senate_card_when_the_export_has_a_senate_breakdown
    html = built_page("keep-up")
    board = built_page("board")
    has_senate_screen = board.include?("?screen=senate") || board.include?('data-screen="senate"')
    assert_equal has_senate_screen, html.include?('href="/board/?screen=senate"'),
                 "the Senate card should show exactly when the board has a Senate breakdown screen"
    # With no Senate screen in today's export the equality above is false == false: say so.
    skip "the export has no Senate breakdown screen, so only the absent case was checked" unless has_senate_screen
  end

  # Site search (Pagefind indexes _site after the build; see site/search/index.html
  # and vote.html). The index itself isn't built here, only the markup it reads.
  def test_search_page_has_the_fallback_until_pagefind_loads
    html = built_page("search")
    assert_includes html, 'id="search"'
    assert_includes html, "data-search-fallback"
    # The fallback is removed only after the UI is constructed.
    script = html[/new PagefindUI.*?<\/script>/m]
    refute_nil script
    assert_includes script, "remove()"
    assert_operator script.index("remove()"), :>, script.index("new PagefindUI")
  end

  # The full roll call keeps every row in the HTML (no JS, Ctrl-F once shown);
  # filters.js shows the first 50 and the hidden "Show all" button.
  def test_vote_page_roll_call_has_every_row_and_a_show_all_button
    v = JSON.parse(File.read(File.join(DATA_OUT, "votes.json")))["votes"].first
    html = built_page("votes/#{v["congress"]}/#{v["chamber"]}/#{v["session"]}/#{v["roll_number"]}")
    roll = html[%r{<section[^>]*aria-labelledby="roll-h".*?</section>}m]
    refute_nil roll, v["vote_id"]
    tbody = roll[%r{<tbody id="roll-rows" data-limit="50">.*?</tbody>}m]
    refute_nil tbody, v["vote_id"]
    assert_equal roll[/(\d+) members<\/p>/, 1].to_i, tbody.scan("<tr data-row").size, v["vote_id"]
    refute_match(/<tr[^>]* hidden[ >]/, tbody, v["vote_id"])
    assert_match(/<button type="button" class="button"[^>]*data-more="roll-rows" data-more-all data-noun="members" hidden>/, roll)
  end

  def test_vote_pages_set_a_search_title_and_keep_member_lists_out_of_the_index
    # Several votes, so one odd kind (a Speaker election, a vote with no bill) doesn't decide it.
    votes = JSON.parse(File.read(File.join(DATA_OUT, "votes.json")))["votes"].first(5)
    refute_empty votes
    votes.each do |v|
      html = built_page("votes/#{v["congress"]}/#{v["chamber"]}/#{v["session"]}/#{v["roll_number"]}")
      title = html[/data-pagefind-meta="title\[data-title\]" data-title="([^"]*)"/, 1]
      refute_nil title, v["vote_id"]
      assert_match(/\((House|Senate), /, title, v["vote_id"])
      # The roll call list would make every member name match every vote.
      roll = html[/<section[^>]*aria-labelledby="roll-h"[^>]*>/]
      refute_nil roll, v["vote_id"]
      assert_includes roll, "data-pagefind-ignore", v["vote_id"]
    end
  end

  # A member page's own portrait is its one search image (portrait.html,
  # search_image); a vote page tags none, though it may show a sponsor's portrait.
  def test_only_a_member_page_tags_its_own_portrait_as_its_search_image
    member = Dir.glob(File.join(self.class.built, "members", "*", "index.html")).first
    refute_nil member
    id = File.basename(File.dirname(member))
    tags = File.read(member).scan(/<img [^>]*data-pagefind-meta="image\[src\], image_alt\[alt\]"[^>]*>/)
    assert_equal 1, tags.size, id
    assert_includes tags.first, "/225x275/#{id}.jpg", id
    vote = JSON.parse(File.read(File.join(DATA_OUT, "votes.json")))["votes"].first
    html = built_page("votes/#{vote["congress"]}/#{vote["chamber"]}/#{vote["session"]}/#{vote["roll_number"]}")
    refute_includes html, "image[src]"
  end

  # A Senate vote's search title is the question, then the official title (the
  # measure title, else the Senate's vote title, as vote_title.html chooses),
  # escaped once.
  def senate_search_title(vote)
    html = built_page("votes/#{vote["congress"]}/senate/#{vote["session"]}/#{vote["roll_number"]}")
    html[/data-pagefind-meta="title\[data-title\]" data-title="([^"]*)"/, 1]
  end

  def senate_votes
    JSON.parse(File.read(File.join(DATA_OUT, "votes.json")))["votes"].select { |v| v["chamber"] == "senate" }
  end

  def test_senate_vote_search_title_uses_the_measure_title_escaped_once
    # A title with a character that gets escaped, so a double escape would show.
    v = senate_votes.find { |x| x["measure_title"].to_s.strip.match?(/[&<>"']/) }
    refute_nil v, "no Senate measure title with a special character in the export"
    title = senate_search_title(v)
    refute_nil title
    expected = "#{v["question"].strip}: #{v["measure_title"].strip}"
    assert_includes title, CGI.escapeHTML(expected)
  end

  def test_senate_vote_search_title_falls_back_to_the_vote_title
    v = senate_votes.find { |x| x["measure_title"].to_s.strip.empty? && !x["vote_title"].to_s.strip.empty? }
    skip "the export has no Senate vote with a vote title and no measure title" if v.nil?
    title = senate_search_title(v)
    refute_nil title
    assert_includes title, CGI.escapeHTML("#{v["question"].strip}: #{v["vote_title"].strip}")
  end

  # The "Show" filter on results: one label per page, and explainers outweigh
  # the many votes and members that reuse their terms (default.html).
  def test_pages_carry_one_search_filter_and_only_explainers_are_weighted
    vote = JSON.parse(File.read(File.join(DATA_OUT, "votes.json")))["votes"].first
    {
      "votes/#{vote["congress"]}/#{vote["chamber"]}/#{vote["session"]}/#{vote["roll_number"]}" => ["Votes", false],
      "how/vetoes" => ["How it works", true],
      "how/dictionary/cloture" => ["How it works", true],
      "about" => ["About this site", true],
      "about/methodology" => ["About this site", true]
    }.each do |rel, (label, weighted)|
      html = built_page(rel)
      assert_equal [label], html.scan(/data-pagefind-filter="Show:([^"]*)"/).flatten, rel
      assert_equal weighted, html.include?('data-pagefind-weight="4"'), rel
    end
    member = Dir.glob(File.join(self.class.built, "members", "*", "index.html")).first
    refute_nil member
    mhtml = File.read(member)
    assert_equal ["Members"], mhtml.scan(/data-pagefind-filter="Show:([^"]*)"/).flatten
    refute_includes mhtml, "data-pagefind-weight"
  end

  # A page per dictionary term (DictionaryTermPage), so a search for "cloture"
  # finds its definition ahead of the votes that use the word. The dictionary
  # links each term to its page, and its see-also links lead to term pages.
  def test_every_dictionary_term_has_its_own_page
    dictionary = built_page("how/dictionary")
    keys = dictionary.scan(/<dt id="([^"]+)"/).flatten
    refute_empty keys
    keys.each do |key|
      assert_includes dictionary, %(<dt id="#{key}"><a href="/how/dictionary/#{key}/">), key
      html = built_page("how/dictionary/#{key}")
      assert_equal 1, html.scan(/<h1 class="vote-h">/).size, key
      assert_includes html, %(href="/how/dictionary/"), key
    end
    filibuster = built_page("how/dictionary/filibuster")
    assert_includes filibuster, %(<h1 class="vote-h">Filibuster (Senate)</h1>)
    assert_includes filibuster, %(<a href="/how/dictionary/cloture/">Cloture (Senate)</a>)
    assert_match(/<meta name="description" content="[^"]*filibuster/i, filibuster)
  end

  # How independents are counted: listed on the /how/ hub and linked from the
  # Methodology page's "Independents" entry and the caucuses page (not the
  # footer), and every link to another page of this site leads to a built page.
  def test_independents_page_is_linked_and_its_links_resolve
    html = built_page("how/independents")
    assert_includes html, %(<h1 class="vote-h">How independents are counted</h1>)
    %w[caucusing chamber-counts majority this-site sources].each { |id| assert_includes html, %(<section id="#{id}">) }
    html.scan(%r{href="(/[^"#]*)[^"]*"}).flatten.uniq.reject { |url| url.end_with?(".css", ".js", ".xml", ".svg", ".png", ".ico", ".webmanifest") }.each do |url|
      assert File.exist?(File.join(self.class.built, url, "index.html")), url
    end
    link = %(<a href="/how/independents/">How independents are counted</a>)
    %w[how about/methodology how/caucuses].each do |rel|
      assert_includes built_page(rel).sub(%r{<footer.*</footer>}m, ""), link, rel
    end
  end

  # Each explainer video (videos.yml) is on its term's page as a click-to-load
  # card, and its key is a real dictionary term. The built page loads nothing
  # from YouTube: no player, thumbnail or script until a reader clicks.
  def test_dictionary_term_pages_show_their_explainer_videos
    videos = YAML.load_file(File.expand_path("../_data/videos.yml", __dir__))
    refute_empty videos
    videos.each do |v|
      assert_match(/\A[\w-]{11}\z/, v["youtube_id"], v["key"])
      html = built_page("how/dictionary/#{v["key"]}")
      assert_includes html, %(href="https://youtu.be/#{v["youtube_id"]}" data-video="#{v["youtube_id"]}"), v["key"]
      assert_includes html, %(<script src="/assets/js/video.js" defer>), v["key"]
      assert_includes html, %(href="/privacy/#video"), v["key"]
      refute_match(/<iframe|ytimg\.com|youtube-nocookie\.com|src="[^"]*youtube/, html, v["key"])
    end
    refute_includes built_page("how/dictionary/filibuster"), "youtu.be"
    assert_includes built_page("privacy"), %(<section id="video">)
    # The channel trailer (_config.yml youtube_trailer) on About, the same way.
    trailer = YAML.load_file(File.expand_path("../_config.yml", __dir__))["youtube_trailer"]
    assert_match(/\A[\w-]{11}\z/, trailer)
    about = built_page("about")
    assert_includes about, %(href="https://youtu.be/#{trailer}" data-video="#{trailer}")
    refute_match(/<iframe|ytimg\.com|youtube-nocookie\.com|src="[^"]*youtube/, about)
  end

  # /how/videos/ lists every video in videos.yml as a click-to-load card with a
  # link to its term, and the /how/ hub links to it. Nothing loads from YouTube.
  def test_videos_page_lists_every_explainer_video
    videos = YAML.load_file(File.expand_path("../_data/videos.yml", __dir__))
    html = built_page("how/videos")
    videos.each do |v|
      assert_includes html, %(href="https://youtu.be/#{v["youtube_id"]}" data-video="#{v["youtube_id"]}"), v["key"]
      assert_includes html, %(href="/how/dictionary/#{v["key"]}/"), v["key"]
    end
    assert_equal videos.size, html.scan("data-video=").size
    # The privacy note is said once for the page, not under every card.
    assert_equal 1, html.scan(%(href="/privacy/#video")).size
    refute_includes html, "<figcaption"
    refute_match(/<iframe|ytimg\.com|youtube-nocookie\.com|src="[^"]*youtube/, html)
    assert_includes built_page("how"), %(<a href="/how/videos/">Explainer videos</a>)
  end

  # A vote page's "What's this?" link goes to the term's own page.
  def test_vote_pages_link_the_terms_own_dictionary_page
    vote = JSON.parse(File.read(File.join(DATA_OUT, "votes.json")))["votes"].find do |v|
      v["chamber"] == "senate" && v["question"].to_s.match?(/cloture/i)
    end
    refute_nil vote, "no cloture vote in the export"
    html = built_page("votes/#{vote["congress"]}/senate/#{vote["session"]}/#{vote["roll_number"]}")
    assert_includes html, %(href="/how/dictionary/cloture/")
    refute_includes html, %(href="/how/dictionary/#cloture")
  end

  # Search matches every word of a query, so /find/ says "my representative",
  # the words a newcomer types.
  def test_find_page_says_my_representative
    assert_includes built_page("find"), "Who is my representative, and who are my senators?"
  end

  # The build copy in this test already leaves node_modules out; this guards the
  # site's own exclude list, which keeps the npm manifests out of the published pages.
  def test_built_site_has_no_npm_manifests
    leaked = Dir.glob(File.join(self.class.built, "**", "{package.json,package-lock.json}"))
    assert_empty leaked
  end

  # Member page maps (Yan.member_map, from the committed district map): every
  # current voting member with a page gets one, with exactly one marked area for
  # a representative; former members and delegates get none.
  def test_member_maps_show_for_current_voting_members_only
    members = JSON.parse(File.read(File.join(DATA_OUT, "members.json")))["members"]
    checked = Hash.new(0)
    members.each do |m|
      file = File.join(self.class.built, "members", m["bioguide_id"], "index.html")
      next unless File.exist?(file)

      html = File.read(file)
      mapped = m["is_current"] && m["is_voting_member"]
      assert_equal mapped, html.include?("data-mmap"), m["bioguide_id"]
      checked[mapped] += 1
      next unless mapped && m["chamber"] == "house"

      section = html[/<section aria-labelledby="map-h".*?<\/section>/m]
      # No places row assumed: some districts have no incorporated place (Hawaii's 2nd).
      assert_equal 1, section.scan(/<path class="on"/).size, m["bioguide_id"]
    end
    assert_operator checked[true], :>, 400
    assert_operator checked[false], :>, 0
  end

  # Member pages' "On this page" row (_layouts/member.html, jumpnav.js): one
  # link per group the page has, in page order, each to an id that's on the
  # page once; every group is linked. Where campaign finance shows, each of its
  # three totals says in a line what it counts.
  def test_member_pages_link_each_group_from_the_jump_row
    # Member pages only (by bioguide ID), not /members/report-cards/ and the like.
    pages = Dir.glob(File.join(self.class.built, "members", "*", "index.html")).select { |f| File.basename(File.dirname(f)).match?(/\A[A-Z]\d{6}\z/) }
    refute_empty pages
    with_money = 0
    pages.each do |file|
      html = File.read(file)
      rel = file.delete_prefix(self.class.built)
      nav = html[%r{<nav class="jumpnav small" aria-label="On this page"[^>]*>.*?</nav>}m]
      refute_nil nav, rel
      assert_includes html, %(<script src="/assets/js/jumpnav.js" defer></script>), rel
      linked = nav.scan(/href="#([^"]+)"/).flatten
      groups = html.scan(/<(?:div|section) id="([^"]+)"[^>]* class="group\b/).flatten
      assert_equal groups, linked, rel
      assert_includes linked, "voting-record", rel
      linked.each { |id| assert_equal 1, html.scan(%(id="#{id}")).size, "#{rel} ##{id}" }
      next unless linked.include?("campaign-finance")

      with_money += 1
      money = html[%r{<section id="campaign-finance".*?</section>}m]
      assert_equal 3, money.scan('<span class="def">').size, rel
    end
    puts "jump row: #{pages.size} member pages, #{with_money} with campaign finance"
  end

  # The member votes-by-area include (_includes/member_vote_areas.html), rendered
  # on its own from rows shaped like Yan.member_vote_areas returns: the committed
  # export has no votes_by_area yet, so no built page shows the table.
  def render_vote_areas(shown, more: [], chamber: "house", **flags)
    Jekyll.logger.log_level = :error
    site = Jekyll::Site.new(Jekyll.configuration("source" => SITE, "quiet" => true))
    areas = { "shown" => shown, "more" => more, "has_rules" => false, "has_nominations" => false }.merge(flags.transform_keys(&:to_s))
    template = Liquid::Template.parse("{% include member_vote_areas.html areas=areas basis=basis chamber=chamber %}")
    context = Liquid::Context.new({ "areas" => areas, "basis" => "the Democratic majority", "chamber" => chamber },
                                  {}, { site: site, page: {} })
    template.render(context)
  end

  def area_row(name, with_majority: nil, **extra)
    { "area" => name, "roll_calls" => 3, "yes_votes" => 2, "no_votes" => 1, "present_votes" => 0,
      "missed_votes" => 0, "with_party_majority_pct" => with_majority }.merge(extra.transform_keys(&:to_s))
  end

  # The same-state senators include (_includes/member_agreement.html), rendered on
  # its own from rows shaped like Yan.member_agreement returns: the committed
  # export has no agreement yet, so no built page shows the table.
  def test_agreement_links_each_colleague_and_shows_a_dash_with_no_votes_both_cast
    Jekyll.logger.log_level = :error
    site = Jekyll::Site.new(Jekyll.configuration("source" => SITE, "quiet" => true))
    colleagues = [
      { "name" => "Pat O'Neil", "party" => "D", "url" => "/members/O000001/", "both_voted" => 880,
        "same_votes" => 850, "different_votes" => 30, "same_votes_pct" => 96.6 },
      { "name" => "Sam Lee", "party" => "R", "url" => "/members/L000002/", "both_voted" => 0,
        "same_votes" => 0, "different_votes" => 0, "same_votes_pct" => nil }
    ]
    template = Liquid::Template.parse("{% include member_agreement.html colleagues=colleagues name=name %}")
    html = template.render(Liquid::Context.new({ "colleagues" => colleagues, "name" => "Alex <Example>" },
                                               {}, { site: site, page: {} }))
    assert_includes html, %(<a class="link" href="/members/O000001/">Pat O&#39;Neil</a>)
    assert_includes html, %(<td class="r">880</td><td class="r">850</td><td class="r">30</td><td class="r">96.6%</td>)
    assert_includes html, %(<td class="r">0</td><td class="r">0</td><td class="r">0</td><td class="r">—</td>)
    assert_includes html, "both Alex &lt;Example&gt; and"
    assert_includes html, "at least 20 of the same roll calls"
  end

  # A pair who shared few roll calls (an appointee's few weeks) gets counts but
  # no share: 1 of 1 would read "100.0%". The share starts at 20 both voted.
  def test_agreement_shows_the_share_only_from_twenty_roll_calls_both_voted
    Jekyll.logger.log_level = :error
    site = Jekyll::Site.new(Jekyll.configuration("source" => SITE, "quiet" => true))
    row = ->(both, same, pct) {
      { "name" => "Sen. #{both}", "party" => "D", "url" => "/members/X#{both}/", "both_voted" => both,
        "same_votes" => same, "different_votes" => both - same, "same_votes_pct" => pct }
    }
    template = Liquid::Template.parse("{% include member_agreement.html colleagues=colleagues name=name %}")
    html = template.render(Liquid::Context.new({ "colleagues" => [row.(1, 1, 100.0), row.(19, 19, 100.0), row.(20, 0, 0.0)],
                                                 "name" => "Alex" }, {}, { site: site, page: {} }))
    assert_includes html, %(<td class="r">1</td><td class="r">1</td><td class="r">0</td><td class="r">—</td>)
    assert_includes html, %(<td class="r">19</td><td class="r">19</td><td class="r">0</td><td class="r">—</td>)
    assert_includes html, %(<td class="r">20</td><td class="r">0</td><td class="r">20</td><td class="r">0.0%</td>)
    refute_includes html, "100.0%"
  end

  # The section on built member pages, from the export's agreement rows: the
  # first senator with rows has one colleague, the second has two (the fixture
  # adds one; see write_two_colleague_agreement).
  def test_member_page_agreement_heading_is_singular_for_one_colleague
    id = agreement_member_ids.first
    skip "no member in data/out has agreement rows yet" unless id
    html = built_page("members/#{id}")
    assert_includes html, "Compared with the other senator from"
    refute_includes html, "Compared with the other senators from"
    assert_equal 1, html[/<table class="roll nums m-agreement">.*?<\/table>/m].scan("<tr><th scope=\"row\">").size
  end

  def test_member_page_agreement_heading_is_plural_for_two_colleagues
    id = agreement_member_ids[1]
    skip "fewer than two members in data/out have agreement rows" unless id
    html = built_page("members/#{id}")
    assert_includes html, "Compared with the other senators from"
    assert_equal 2, html[/<table class="roll nums m-agreement">.*?<\/table>/m].scan("<tr><th scope=\"row\">").size
  end

  def agreement_member_ids
    self.class.agreement_member_files(self.class::DATA).map { |f| File.basename(f, ".json") }
  end

  def test_vote_areas_pluralize_the_more_area_summary
    one = render_vote_areas([area_row("Health", with_majority: 80)], more: [area_row("Taxation", with_majority: 50)])
    assert_includes one, ">1 more area<"
    refute_includes one, "1 more areas"
    two = render_vote_areas([area_row("Health")], more: [area_row("Taxation"), area_row("Energy")])
    assert_includes two, ">2 more areas<"
    none = render_vote_areas([area_row("Health")])
    refute_includes none, "more area"
    refute_includes none, "<details"
  end

  def test_vote_areas_show_a_dash_when_there_was_no_majority_and_a_percent_when_there_was
    html = render_vote_areas([area_row("Health", with_majority: 80), area_row("Taxation")])
    health = html[/<tr><th scope="row">Health.*?<\/tr>/m]
    taxation = html[/<tr><th scope="row">Taxation.*?<\/tr>/m]
    assert_includes health, '<td class="r">80%</td>'
    assert_includes taxation, '<td class="r">—</td>'
    refute_includes taxation, "%"
  end

  def test_vote_areas_notes_name_rules_and_nominations_only_when_those_rows_exist
    plain = render_vote_areas([area_row("Health")])
    refute_includes plain, "Rules for floor debate is not a CRS area"
    refute_includes plain, "Nominations is not a CRS area"
    both = render_vote_areas([area_row("Health")], has_rules: true, has_nominations: true)
    assert_includes both, "Rules for floor debate is not a CRS area"
    assert_includes both, "Nominations is not a CRS area"
    rules_only = render_vote_areas([area_row("Health")], has_rules: true)
    assert_includes rules_only, "Rules for floor debate is not a CRS area"
    refute_includes rules_only, "Nominations is not a CRS area"
  end

  def test_vote_areas_senate_note_about_amendments_shows_for_senators_only
    note = "A vote on an amendment counts under the bill it would amend."
    assert_includes render_vote_areas([area_row("Health")], chamber: "senate"), note
    refute_includes render_vote_areas([area_row("Health")], chamber: "house"), note
  end

  # /votes/parties/: one section's chamber blocks, by their h3.
  def party_chambers(section_id)
    section = built_page("votes/parties")[%r{<section id="#{section_id}">.*?</section>}m]
    refute_nil section
    section.split("<h3>").drop(1).to_h { |part| [part[/\A[^<]+/], part] }
  end

  def test_party_majorities_give_each_kind_one_bar_per_caucus_in_party_order
    %w[opposite-sides unity].each do |id|
      chambers = party_chambers(id)
      assert_equal %w[House Senate], chambers.keys
      chambers.each_value do |html|
        groups = html.scan(%r{<ul class="party-bars nums">(.*?)</ul>}m).flatten
        refute_empty groups
        groups.each do |g|
          assert_equal ["Democratic caucus", "Republican caucus"], g.scan(%r{<li[^>]*>\s*<span>([^<]+)</span>}).flatten
        end
        assert_equal "All roll calls", html[%r{<span class="party-kind"><b>([^<]+)</b>}, 1]
      end
    end
  end

  def test_party_majorities_opposite_sides_shares_add_up_and_match_the_table
    party_chambers("opposite-sides").each do |name, html|
      html.scan(%r{<ul class="party-bars nums">(.*?)</ul>}m).flatten.each do |g|
        pcts = g.scan(%r{<span class="party-n">([\d.]+)%}).flatten.map(&:to_f)
        assert_in_delta 100.0, pcts.sum, 0.11, "#{name}: #{pcts}"
      end
      html.scan(%r{<tr><th scope="row">.*?</tr>}m).each do |tr|
        _roll, opposed, d, r, = tr.scan(%r{<td class="r">([\d,]+)</td>}).flatten.map { |n| n.delete(",").to_i }
        assert_equal opposed, d + r, "#{name}: #{tr}"
      end
    end
  end

  # Before the export carries each caucus's Yeas and Nays, both sections say so
  # instead of drawing bars, and the head has no Congress.
  def test_party_majorities_say_the_counts_are_not_available_before_the_export_has_them
    html = built_page("votes/parties", built: self.class.built_without_new_exports)
    assert_equal 2, html.scan("<p class=\"empty\">These counts aren't available yet.</p>").size
    refute_includes html, "party-bars"
    refute_includes html, "<h3>"
    assert_includes html, '<span class="kicker muted">Votes</span>'
  end

  # With both caucuses always on the same side, each chamber's kinds of vote
  # say there were none on opposite sides, with no bars in the first section.
  def test_party_majorities_say_so_when_no_roll_call_had_the_majorities_on_opposite_sides
    html = built_page("votes/parties", built: self.class.built_with_no_opposite_sides)
    opposite = html[%r{<section id="opposite-sides">.*?</section>}m]
    refute_nil opposite
    refute_includes opposite, "party-bars"
    assert_includes opposite, '<p class="small soft">No roll calls on opposite sides.</p>'
    assert_includes opposite, "0 on opposite sides"
    # The unity section still has its bars: every vote had a majority position.
    unity = html[%r{<section id="unity">.*?</section>}m]
    assert_includes unity, "party-bars"
    assert_includes unity, '<span class="party-n">100.0%</span>'
  end

  def test_votes_list_filters_by_caucus_majority_sides
    page = built_page("votes")
    assert_includes page, '<select id="v-sides" class="field" name="sides" data-filter="sides">'
    assert_includes page, '<option value="opposite">On opposite sides</option><option value="same">On the same side</option>'
    sides = page.scan(/data-sides="([^"]*)"/).flatten
    assert_equal page.scan(/data-area="/).size, sides.size
    assert_empty sides.uniq - ["opposite", "same", ""]
    assert_includes sides, "opposite"
  end

  def test_policy_areas_caucus_sides_fit_within_the_roll_calls
    page = built_page("policy-areas")
    assert_includes page, '<th scope="col" class="r">Caucus majorities on opposite sides</th><th scope="col" class="r">On the same side</th>'
    rows = page.scan(%r{<tr><th scope="row">.*?</tr>}m)
    refute_empty rows
    rows.each do |tr|
      _m, house, senate, roll, opposed, agreed = tr.scan(%r{<td class="r">(\d+)</td>}).flatten.map(&:to_i)
      assert_equal roll, house + senate, tr
      assert_operator opposed + agreed, :<=, roll, tr
    end
  end

  def test_policy_areas_list_measures_introduced_and_with_a_roll_call
    page = built_page("policy-areas")
    section = page[%r{<section class="section" id="introduced".*?</section>}m]
    refute_nil section
    doc = JSON.parse(File.read(File.join(DATA, "policy_area_introduced.json")))["congresses"][0]
    assert_includes section, "Of the #{Yan.with_commas(doc["introduced"])} bills and resolutions introduced in the 119th Congress"
    rows = section.scan(%r{<tr class="introduced-row">.*?</tr>}m)
    assert_equal doc["areas"].size, rows.size
    rows.each do |tr|
      introduced, with = tr.scan(%r{<td class="r">([\d,]+)</td>}).flatten.map { |n| n.delete(",").to_i }
      assert_operator with, :<=, introduced, tr
    end
    # A CRS area with a page links to it; the unassigned row has none.
    assert(rows.any? { |tr| tr.include?('<a class="link" href="/policy-areas/') })
    assert(rows.any? { |tr| tr.include?('<th scope="row">Not yet assigned</th>') })
  end

  # Before the first data run that writes policy_area_introduced.json, the
  # plugin falls back to no Congresses and the page leaves the section out,
  # keeping the rest.
  def test_policy_areas_leave_out_the_introduced_section_without_the_export_file
    html = built_page("policy-areas", built: self.class.built_without_new_exports)
    refute_includes html, 'id="introduced"'
    refute_includes html, "introduced-row"
    assert_includes html, "<h1"
    assert_includes html, '<th scope="row">'
  end

  def test_party_majorities_are_linked_from_explore_and_votes
    assert_includes built_page("explore"), '<a href="/votes/parties/">Party majorities</a>'
    assert_includes built_page("votes"), '<a class="link" href="/votes/parties/">'
  end

  # /trends/: one section's chamber blocks, by their h3.
  def trend_chambers(section_id)
    section = built_page("trends")[%r{<section id="#{section_id}">.*?</section>}m]
    refute_nil section
    section.split("<h3>").drop(1).to_h { |part| [part[/\A[^<]+/], part] }
  end

  def table_rows(html)
    html.scan(%r{<tr><th scope="row">.*?</tr>}m).map do |tr|
      tr.scan(%r{<td class="r">([^<]*)</td>}).flatten
    end
  end

  def test_trends_give_each_chamber_a_column_and_a_table_row_per_month
    %w[majorities not-voting margins].each do |id|
      chambers = trend_chambers(id)
      assert_equal %w[House Senate], chambers.keys, id
      chambers.each do |name, html|
        columns = html.scan(/<span class="m-month" /).size
        assert_operator columns, :>, 0, "#{id} #{name}"
        assert_equal columns, table_rows(html).size, "#{id} #{name}"
      end
    end
  end

  # A month with nothing to show gets a dot, never alongside a bar, and the key
  # explains the dot only when one is shown. Majority and margin columns are full
  # height whenever they have data, so there an empty column always has the dot;
  # a Not Voting column can be empty at 0% without one.
  def test_trends_mark_empty_months
    %w[majorities not-voting margins].each do |id|
      trend_chambers(id).each do |name, html|
        cols = html.split('<span class="m-month" ').drop(1).map { |c| c.split("</div>").first }
        cols.each do |col|
          nil_mark = col.include?('<i class="nil">')
          bars = col.include?("height:")
          refute(nil_mark && bars, "#{id} #{name}: #{col}")
          assert(nil_mark, "#{id} #{name}: #{col}") if !bars && id != "not-voting"
        end
        assert_equal cols.any? { |c| c.include?('<i class="nil">') }, html.include?('<i class="sw nil"'), "#{id} #{name}"
      end
    end
  end

  def test_trends_majority_counts_add_up
    trend_chambers("majorities").each do |name, html|
      table_rows(html).each do |roll_calls, both, opposed, agreed, _pct|
        n = ->(s) { s.delete(",").to_i }
        assert_equal n.(both), n.(opposed) + n.(agreed), "#{name}: #{[both, opposed, agreed]}"
        assert_operator n.(both), :<=, n.(roll_calls), name
      end
      # Each column with roll calls is full height: its two parts add up to 100%.
      html.scan(%r{<span class="m-month" [^>]*>(.*?)</span>\s*(?=<span class="m-month"|</div>)}m).flatten.each do |col|
        heights = col.scan(/height: ([\d.]+)%/).flatten.map(&:to_f)
        assert_in_delta 100.0, heights.sum, 0.11, "#{name}: #{col}" unless heights.empty?
      end
    end
  end

  def test_trends_not_voting_columns_share_one_scale
    html = built_page("trends")[%r{<section id="not-voting">.*?</section>}m]
    tops = html.scan(/Top of scale: (\d+)%/).flatten.uniq
    assert_equal 1, tops.size
    top = tops.first.to_f
    trend_chambers("not-voting").each do |name, html_c|
      pcts = table_rows(html_c).filter_map { |r| r.last[/\A([\d.]+)%\z/, 1]&.to_f }
      refute_empty pcts, name
      assert_operator pcts.max, :<=, top, name
    end
  end

  def test_trends_margin_counts_add_up_and_columns_are_full_height
    trend_chambers("margins").each do |name, html|
      n = ->(s) { s.delete(",").to_i }
      rows = table_rows(html)
      rows.each do |roll_calls, counted, *ranges|
        assert_equal 5, ranges.size, name
        assert_equal n.(counted), ranges.sum(&n), "#{name}: #{[counted, *ranges]}"
        assert_operator n.(counted), :<=, n.(roll_calls), name
      end
      assert_operator rows.sum { |r| n.(r[1]) }, :>, 0, name
      html.scan(%r{<span class="m-month" [^>]*>(.*?)</span>\s*(?=<span class="m-month"|</div>)}m).flatten.each do |col|
        heights = col.scan(/height: ([\d.]+)%/).flatten.map(&:to_f)
        assert_in_delta 100.0, heights.sum, 0.3, "#{name}: #{col}" unless heights.empty?
      end
    end
  end

  # The majorities and margin charts label each part beside the last column
  # (shown at 760px and wider), in stacking order, and their keys keep every
  # labeled entry as a "direct" span for narrower screens. Not Voting has none.
  def test_trends_label_the_majorities_and_margin_charts_directly
    expected = { "majorities" => ["Opposite sides", "Same side"],
                 "margins" => ["1 member", "2 to 5 members", "6 to 10 members", "11 to 25 members", "More than 25 members"] }
    expected.each do |id, labels|
      trend_chambers(id).each do |name, html|
        assert_includes html, '<figure class="m-months labeled">', "#{id} #{name}"
        gutter = html[%r{<span class="m-months-labels[^>]*>(.*?)</span></span>}m, 1]
        refute_nil gutter, "#{id} #{name}"
        assert_equal labels, gutter.scan(%r{</i>([^<]+)}).flatten, "#{id} #{name}"
        ys = gutter.scan(/bottom: ([\d.]+)%/).flatten.map(&:to_f)
        assert_equal ys.sort, ys, "#{id} #{name}"
        assert_equal labels, html.scan(%r{<span class="direct"><i [^>]*></i>([^<]+)</span>}).flatten, "#{id} #{name}"
      end
    end
    trend_chambers("not-voting").each do |name, html|
      refute_includes html, "m-months-labels", name
      refute_includes html, "m-months labeled", name
    end
  end

  def test_trends_are_linked_from_explore
    assert_includes built_page("explore"), '<a href="/trends/">Trends by month</a>'
  end
end

# The checks _plugins/notes.rb makes on each entry, and where `until` falls.
# Loaded here too, so these run without the builds above (the builds load the
# temporary copy's plugin; loading it twice only redefines its constants).
require_relative "../_plugins/notes"

class SiteNotesTest < Minitest::Test
  DAY = Date.new(2026, 12, 21)
  NOTE = { "date" => DAY - 1, "until" => DAY, "text" => "A note.", "source" => "U.S. Senate",
           "url" => "https://www.senate.gov/" }.freeze

  def split(*entries) = SiteNotes.split(entries, DAY)

  def test_a_note_is_current_through_its_until_day
    assert_equal [NOTE], split(NOTE)["current"]
    assert_equal [NOTE], SiteNotes.split([NOTE], DAY + 1)["past"]
  end

  def test_a_file_with_only_comments_means_no_notes
    [nil, false].each { |empty| assert_equal({ "current" => [], "past" => [] }, SiteNotes.split(empty, DAY)) }
  end

  def test_each_required_field_is_checked
    SiteNotes::REQUIRED.each do |key|
      error = assert_raises(ArgumentError) { split(NOTE.merge(key => " ")) }
      assert_includes error.message, "missing #{key}"
      assert_raises(ArgumentError) { split(NOTE.except(key)) }
    end
  end

  def test_dates_url_and_chamber_are_checked
    assert_raises(ArgumentError) { split(NOTE.merge("until" => "next week")) }
    assert_raises(ArgumentError) { split(NOTE.merge("until" => DAY - 2)) }
    assert_raises(ArgumentError) { split(NOTE.merge("url" => "http://www.senate.gov/")) }
    assert_raises(ArgumentError) { split(NOTE.merge("url" => "javascript:alert(1)")) }
    assert_raises(ArgumentError) { split(NOTE.merge("url" => "https://")) }
    assert_raises(ArgumentError) { split(NOTE.merge("url" => "https:///path")) }
    assert_raises(ArgumentError) { split(NOTE.merge("chamber" => "House")) }
    assert_equal 1, split(NOTE.merge("chamber" => "house"))["current"].size
  end

  # more_url is rendered as a link, so only a path on this site gets through.
  def test_more_url_must_be_a_path_on_this_site
    ["javascript:alert(1)", "https://example.com/", "//example.com/", "how/", " ", nil].each do |bad|
      error = assert_raises(ArgumentError, bad.inspect) { split(NOTE.merge("more_url" => bad)) }
      assert_includes error.message, "more_url"
    end
    assert_equal 1, split(NOTE.merge("more_url" => "/how/when-congress-meets/#pro-forma"))["current"].size
  end

  # A `chamber:` line left blank loads as nil: both chambers, as leaving it out.
  def test_a_blank_chamber_means_both
    [nil, " "].each do |blank|
      note = split(NOTE.merge("chamber" => blank))["current"].first
      refute note.key?("chamber")
    end
  end

  def test_notes_with_the_same_date_come_out_in_a_set_order
    a = NOTE.merge("text" => "A note.")
    b = NOTE.merge("text" => "B note.")
    assert_equal ["B note.", "A note."], split(a, b)["current"].map { |n| n["text"] }
    assert_equal ["B note.", "A note."], split(b, a)["current"].map { |n| n["text"] }
  end

  def test_the_file_and_each_entry_must_have_the_right_shape
    assert_raises(ArgumentError) { SiteNotes.split({ "date" => DAY }, DAY) }
    error = assert_raises(ArgumentError) { split(NOTE, "a note") }
    assert_includes error.message, "entry 2"
  end
end

# _plugins/whats_new.rb's order: newest first, then by order within a day
# (highest first), then by file name. Entries come keyed by file name, as
# Jekyll loads _data/whats_new/.
require_relative "../_plugins/whats_new"

class WhatsNewSortTest < Minitest::Test
  def entry(title, date, order = nil)
    { "title" => title, "date" => date }.merge(order ? { "order" => order } : {})
  end

  def titles(entries) = WhatsNew.sorted(entries).map { |e| e["title"] }

  def test_newest_first_and_same_day_by_order
    entries = { "a" => entry("A", Date.new(2026, 12, 21), 1), "b" => entry("B", Date.new(2026, 12, 22), 1),
                "c" => entry("C", Date.new(2026, 12, 21), 2), "d" => entry("D", Date.new(2026, 12, 22), 2) }
    assert_equal %w[D B C A], titles(entries)
    # The order files are read in doesn't matter.
    assert_equal %w[D B C A], titles(entries.to_a.reverse.to_h)
  end

  # No order counts as 0; the same date and order fall back to the file name.
  def test_missing_order_and_ties
    day = Date.new(2026, 12, 21)
    entries = { "z" => entry("Z", day), "m" => entry("M", day, 0), "a" => entry("A", day), "q" => entry("Q", day, 1) }
    assert_equal %w[Q A M Z], titles(entries)
  end

  # Jekyll gives an empty folder as {} and no folder as nil.
  def test_no_files_means_no_entries
    [nil, {}].each { |empty| assert_equal [], WhatsNew.sorted(empty) }
  end

  def test_each_entry_needs_a_date
    good = entry("A", Date.new(2026, 12, 21))
    [entry("B", "2026-12-2x"), entry("B", nil), { "title" => "B" }, "an entry", nil].each do |bad|
      error = assert_raises(ArgumentError) { WhatsNew.sorted({ "good" => good, "2026-12-21-bad" => bad }) }
      assert_includes error.message, "whats_new/2026-12-21-bad.yml needs a date"
    end
  end

  def test_order_must_be_a_whole_number
    ["2", 1.5, nil].each do |bad|
      entries = { "bad" => { "title" => "B", "date" => Date.new(2026, 12, 21), "order" => bad } }
      error = assert_raises(ArgumentError) { WhatsNew.sorted(entries) }
      assert_includes error.message, "whats_new/bad.yml: order must be a whole number"
    end
  end
end

# The notes _plugins/notes.rb writes from floor_status. DAY (Dec. 21, 2026) is
# a Monday; the build time is its noon, Eastern.
class GeneratedNotesTest < Minitest::Test
  MONDAY_NOON = Time.new(2026, 12, 21, 12, 0, 0, "-05:00")

  def status(chamber, next_at, pro_forma: nil, convened_at: nil)
    { chamber => { "convened_at" => convened_at, "next_convene_at" => next_at,
                   "next_convene_pro_forma" => pro_forma } }
  end

  def generated(*statuses, now: MONDAY_NOON) = SiteNotes.generated(statuses.reduce({}, :merge), now)

  def test_a_pro_forma_next_sitting_this_week
    note = generated(status("senate", "2026-12-24T07:00:00-05:00", pro_forma: true)).first
    assert_equal "The Senate's next sitting, Thursday, Dec. 24, is a pro forma session, " \
                 "which usually only opens and closes, with no recorded votes.", note["text"]
    assert_equal "senate", note["chamber"]
    assert_equal Date.new(2026, 12, 21), note["date"]
    assert_equal Date.new(2026, 12, 24), note["until"]
    assert_equal "/how/when-congress-meets/#pro-forma", note["more_url"]
    assert_equal "https://www.senate.gov/legislative/floor_activity_pail.htm", note["url"]
  end

  def test_no_sitting_left_this_week
    note = generated(status("house", "2027-01-04T12:00:00-05:00")).first
    assert_equal "The House is not set to meet again this week. It next meets Monday, Jan. 4.", note["text"]
    assert_equal Date.new(2027, 1, 4), note["until"]
    assert_equal "https://clerk.house.gov/FloorSummary", note["url"]
    refute note.key?("more_url")
  end

  def test_no_sitting_this_week_and_the_next_is_pro_forma
    text = generated(status("senate", "2026-12-28T11:00:00-05:00", pro_forma: true)).first["text"]
    assert_equal "The Senate is not set to meet again this week. Its next sitting, Monday, Dec. 28, " \
                 "is a pro forma session, which usually only opens and closes, with no recorded votes.", text
  end

  def test_a_regular_sitting_this_week_needs_no_note
    assert_empty generated(status("house", "2026-12-23T10:00:00-05:00"))
    # Sunday ends the week: a sitting that day is still this week.
    assert_empty generated(status("house", "2026-12-27T15:00:00-05:00"))
  end

  # On a weekend every sitting is next week's, so "not again this week" says nothing.
  def test_no_week_note_on_a_weekend
    saturday = Time.new(2026, 12, 26, 12, 0, 0, "-05:00")
    assert_empty generated(status("house", "2026-12-28T12:00:00-05:00"), now: saturday)
    assert_equal 1, generated(status("senate", "2026-12-28T12:00:00-05:00", pro_forma: true), now: saturday).size
  end

  def test_nothing_is_said_when_the_data_cannot_back_it
    assert_empty generated(status("house", "2027-01-04T12:00:00-05:00", convened_at: "2026-12-21T09:00:00-05:00"))
    assert_empty generated(status("house", "2026-12-21T09:00:00-05:00", pro_forma: true)) # already passed
    assert_empty generated(status("house", nil, pro_forma: true))
    assert_empty generated(status("house", "not a time", pro_forma: true))
    # Not a string at all: skipped, not a failed build.
    [20_261_224, { "at" => "2026-12-24" }].each { |odd| assert_empty generated(status("house", odd, pro_forma: true)) }
    assert_empty SiteNotes.generated(nil, MONDAY_NOON)
  end

  # The generator puts notes from floor data among the hand-kept current ones,
  # newest first, and keeps them out of the past list.
  def test_the_generator_merges_them_with_hand_kept_notes
    site = Struct.new(:data, :time).new(
      { "notes" => [SiteNotesTest::NOTE.merge("date" => Date.new(2026, 12, 18), "until" => Date.new(2026, 12, 31))],
        "floor_status" => status("senate", "2026-12-24T07:00:00-05:00", pro_forma: true) },
      MONDAY_NOON
    )
    SiteNotes::Generator.new.generate(site)
    current = site.data["site_notes"]["current"]
    assert_equal [true, nil], current.map { |n| n["generated"] }
    assert_empty site.data["site_notes"]["past"]
  end

  def test_one_note_per_chamber_senate_first
    notes = generated(status("house", "2027-01-04T12:00:00-05:00"),
                      status("senate", "2026-12-24T07:00:00-05:00", pro_forma: true))
    assert_equal %w[senate house], notes.map { |n| n["chamber"] }
  end
end
