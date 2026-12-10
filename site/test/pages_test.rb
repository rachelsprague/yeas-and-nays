# Checks of built pages that depend on hand-kept data files: /corrections/
# (_data/corrections.yml) and /keep-up/ (_data/board_screenshots.yml, and the
# Senate card that shows when the export has a Senate breakdown). Run with
# `make pagetest`. Builds a temporary copy of the site, so each case's data
# files can differ from the committed ones, once per run (about half a minute).

require "minitest/autorun"
require "jekyll"
require "tmpdir"
require "fileutils"

class PagesTest < Minitest::Test
  SITE = File.expand_path("..", __dir__)
  DATA_OUT = File.expand_path("../data/out", SITE)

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

  class << self
    attr_reader :built

    def build
      source = Dir.mktmpdir("yan-pages-source")
      @built = Dir.mktmpdir("yan-pages-built")
      Minitest.after_run { [source, @built].each { |d| FileUtils.remove_entry(d) } }
      FileUtils.cp_r(Dir.children(SITE).reject { |n| %w[node_modules _site .jekyll-cache .bundle vendor].include?(n) }
                        .map { |n| File.join(SITE, n) }, source)
      # assets/brand is a relative symlink to the repo's brand/, dangling in the copy.
      FileUtils.rm_f(File.join(source, "assets", "brand"))
      File.write(File.join(source, "_data", "corrections.yml"), CORRECTIONS)
      # No date file: the screenshots haven't been taken.
      FileUtils.rm_f(File.join(source, "_data", "board_screenshots.yml"))
      Jekyll.logger.log_level = :error
      config = Jekyll.configuration("source" => source, "destination" => @built, "quiet" => true,
                                    "yan_data" => DATA_OUT)
      Jekyll::Site.new(config).process
    end
  end

  build

  def built_page(rel)
    File.read(File.join(self.class.built, rel, "index.html"))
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

  def test_keep_up_without_a_screenshot_date_has_cards_and_no_images
    html = built_page("keep-up")
    refute_includes html, "Pictures of each screen, taken"
    refute_includes html, 'class="board-shot"'
    assert_includes html, 'class="shot-card"'
    assert_includes html, 'href="/board/?screen=today"'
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
end
