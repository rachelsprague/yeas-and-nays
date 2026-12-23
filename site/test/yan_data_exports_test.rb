# _plugins/exports.rb: the /data/ page's export files (_data/exports/) in
# `order`, lowest first, with each file's id and order checked. Entries come
# keyed by file name, as Jekyll loads the folder.

require "minitest/autorun"
require "jekyll"
require "tmpdir"
require_relative "../_plugins/exports"

class ExportsSortTest < Minitest::Test
  def entry(id, order) = { "id" => id, "order" => order, "heading" => id.capitalize }

  def ids(entries) = Exports.sorted(entries).map { |e| e["id"] }

  def test_lowest_order_first_whatever_order_files_are_read_in
    entries = { "b" => entry("b", 20), "c" => entry("c", 5), "a" => entry("a", 10) }
    assert_equal %w[c a b], ids(entries)
    assert_equal %w[c a b], ids(entries.to_a.reverse.to_h)
  end

  # Jekyll gives an empty folder as {} and no folder as nil.
  def test_no_files_means_no_entries
    [nil, {}].each { |empty| assert_equal [], Exports.sorted(empty) }
  end

  def test_id_must_be_the_file_name
    [entry("votes", 10), { "order" => 10 }, "an entry", nil].each do |bad|
      error = assert_raises(ArgumentError) { Exports.sorted({ "trends" => bad }) }
      assert_includes error.message, "exports/trends.yml: id must be trends"
    end
  end

  def test_order_must_be_a_whole_number
    ["10", 1.5, nil].each do |bad|
      error = assert_raises(ArgumentError) { Exports.sorted({ "trends" => entry("trends", bad) }) }
      assert_includes error.message, "exports/trends.yml: order must be a whole number"
    end
  end

  def test_each_file_needs_a_heading
    [nil, "", "  ", 10].each do |bad|
      error = assert_raises(ArgumentError) { Exports.sorted({ "trends" => entry("trends", 10).merge("heading" => bad) }) }
      assert_includes error.message, "exports/trends.yml needs a heading"
    end
  end

  def test_no_two_files_share_an_order
    entries = { "votes" => entry("votes", 10), "trends" => entry("trends", 30), "meta" => entry("meta", 30) }
    error = assert_raises(ArgumentError) { Exports.sorted(entries) }
    assert_includes error.message, "exports/meta.yml, exports/trends.yml share order 30"
  end

  # Exports.load reads a folder as Jekyll does: only .yml files, keyed by name.
  def test_load_reads_only_the_yml_files
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "votes.yml"), "id: votes\norder: 20\nheading: Votes\n")
      File.write(File.join(dir, "meta.yml"), "id: meta\norder: 10\nheading: Summary\n")
      File.write(File.join(dir, "README.md"), "# Not an export\n")
      assert_equal %w[meta votes], Exports.load(dir).map { |e| e["id"] }
    end
  end

  # The committed files pass the same checks the build makes.
  def test_the_committed_files_load
    refute_empty Exports.load(File.expand_path("../_data/exports", __dir__))
  end
end
