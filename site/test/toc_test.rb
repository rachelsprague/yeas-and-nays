# Checks of the built pages' contents lists: the "On this page" list on prose
# pages (_includes/toc.html) and the dictionary's "Terms" list. Run with
# `make toctest`. Builds the site once into a temporary folder (about half a
# minute), so it runs apart from the faster plugin tests.

require "minitest/autorun"
require "jekyll"
require "tmpdir"
require "fileutils"

class TocTest < Minitest::Test
  SITE = File.expand_path("..", __dir__)
  SECTION_WITH_H2 = %r{<section id="([^"]+)">\s*<h2}
  TOC = %r{<nav class="toc small" aria-label="On this page"[^>]*>(.*?)</nav>}m
  INCLUDE = /\{%-?\s*include toc\.html(?:\s[^%]*)?-?%\}/
  # Pages that use the list today; one dropping out of the search fails.
  EXPECTED = %w[about about/methodology privacy how/bills how/voting how/missed-votes how/house-and-senate
                how/opening-prayers how/expulsion how/when-congress-meets how/new-congress
                how/amendments-between-chambers how/caucuses how/independents how/leaders how/vetoes how/censure how/war-powers data bills].freeze
  LINK = %r{<li><a href="#([^"]+)">([^<]+)</a></li>}

  class << self
    attr_reader :built

    def build
      @built = Dir.mktmpdir("yan-toc-test")
      Minitest.after_run { FileUtils.remove_entry(@built) }
      Jekyll.logger.log_level = :error
      config = Jekyll.configuration("source" => SITE, "destination" => @built, "quiet" => true)
      Jekyll::Site.new(config).process
    end
  end

  build

  def built_page(rel)
    File.read(File.join(self.class.built, rel, "index.html"))
  end

  def page_ids(html)
    html.scan(/\sid="([^"]+)"/).flatten
  end

  # Pages whose source asks for the list (the include is placed by hand).
  def prose_pages
    Dir.glob(File.join(SITE, "**", "index.html"))
       .reject { |p| p.include?("/node_modules/") || p.include?("/_site/") }
       .select { |p| File.read(p).match?(INCLUDE) }
       .map { |p| File.dirname(p).delete_prefix(SITE).delete_prefix("/") }
  end

  def test_finds_the_explainer_pages
    assert_empty EXPECTED - prose_pages
  end

  # Each list links every section that opens with an h2, in page order, and
  # each link lands on an element of the built page.
  def test_each_prose_page_lists_its_sections
    prose_pages.each do |rel|
      html = built_page(rel)
      ids = html.scan(SECTION_WITH_H2).flatten
      list = html[TOC, 1]
      assert_operator ids.size, :>=, 2, "#{rel} has fewer than two sections (is a section tag not `<section id=\"...\">`?)"
      refute_nil list, "#{rel} has no On this page list"
      links = list.scan(LINK)
      assert_equal ids, links.map(&:first), "#{rel}: list differs from the page's sections"
      links.each { |id, title| refute_empty title.strip, "#{rel}: empty title for ##{id}" }
      assert_empty links.map(&:first) - page_ids(html), "#{rel}: a link has no target"
    end
  end

  def test_each_list_appears_once_before_the_text
    prose_pages.each do |rel|
      html = built_page(rel)
      next unless html[TOC]

      assert_equal 1, html.scan(%(aria-label="On this page")).size, "#{rel}: list shown more than once"
      prose = html.index('<div class="prose')
      refute_nil prose, "#{rel}: no prose text"
      assert_operator html.index(%(aria-label="On this page")), :<, prose, rel
    end
  end

  # The dictionary lists every term, in order, and each link lands on its entry.
  def test_dictionary_lists_every_term
    html = built_page("how/dictionary")
    list = html[%r{<nav class="toc small wide-only" aria-label="Terms"[^>]*>(.*?)</nav>}m, 1]
    refute_nil list, "dictionary has no Terms list"
    entries = html.scan(/<dt id="([^"]+)"/).flatten
    refute_empty entries
    links = list.scan(LINK).map(&:first)
    assert_equal entries, links
    assert_empty links - page_ids(html), "a term link has no target"
    assert_equal entries.uniq, entries, "duplicate term ids"
  end
end
