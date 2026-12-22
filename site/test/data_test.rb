# Checks of the site's own files against the exported data in data/out/. Run
# with `make datatest`. The hourly data job changes that data, so these run
# after it (.github/workflows/data-check.yml) rather than with yan_data_test.rb.

require "minitest/autorun"
require "jekyll"
require "yaml"
require "json"
require_relative "../_plugins/yan_data"

class DataTest < Minitest::Test
  OUT = File.expand_path("../../data/out", __dir__)

  # Every question in the exported votes has a definition, so a new kind of
  # vote gets one in procedures.yml rather than showing none.
  def test_every_exported_question_has_a_definition
    procedures = YAML.load_file(File.expand_path("../_data/procedures.yml", __dir__))
    votes = JSON.parse(File.read(File.join(OUT, "votes.json")))["votes"]
    assert_empty votes.reject { |v| Yan.procedure(v, procedures) }.map { |v| v["question"] }.uniq
  end

  # Every entry in _data/member_resolutions.yml names a member in the export
  # and a resolution with a roll call in it, which the build would otherwise
  # leave off the member's page without a word (Yan.member_resolutions). The
  # member has a position on some roll call, so the build makes them a member
  # page to show it on (a Delegate has none on a resolution's own roll calls).
  def test_every_member_resolution_has_a_member_and_a_roll_call
    entries = YAML.load_file(File.expand_path("../_data/member_resolutions.yml", __dir__))
    votes = JSON.parse(File.read(File.join(OUT, "votes.json")))["votes"]
    members = JSON.parse(File.read(File.join(OUT, "members.json")))["members"].to_h { |m| [m["bioguide_id"], m] }
    voted = votes.filter_map { |v| Yan.bill_url(v) }.uniq
    entries.each_with_index { |e, i| Yan.member_resolution_url(e, i) }
    assert_empty entries.reject { |e| members.key?(e["bioguide_id"]) }.map { |e| e["bioguide_id"] }
    assert_empty entries.reject { |e| voted.include?(Yan.bill_url(e)) }.map { |e| Yan.bill_url(e) }
    with_page = ->(m) { (m["congresses"] || []).any? { |c| c["roll_calls"].to_i.positive? } }
    assert_empty entries.reject { |e| (m = members[e["bioguide_id"]]).nil? || with_page.call(m) }.map { |e| e["bioguide_id"] }
  end

  # Every current representative in the exported data has a seat on the map
  # for the exported Congress, so district numbering matches after a switchover.
  def test_every_current_representative_is_on_the_current_map
    congress = JSON.parse(File.read(File.join(OUT, "meta.json")))["congress"]
    doc = JSON.parse(File.read(File.expand_path("../_maps/#{congress}.json", __dir__)))
    seats = doc["districts"].map { |d| [d["state"], d["district"]] }
    reps = JSON.parse(File.read(File.join(OUT, "members.json")))["members"]
               .select { |m| m["is_current"] && m["is_voting_member"] && m["chamber"] == "house" }
    assert_empty reps.map { |m| [m["state"], m["district"].to_i] } - seats
  end

  # The /data/ page's field list (_data/exports.yml) matches the exported
  # files: every field in them is listed, with the type its values have, and
  # every field listed is in them. Rules at the top of exports.yml.
  def test_data_page_lists_every_exported_field
    check = ExportCheck.new(YAML.load_file(File.expand_path("../_data/exports.yml", __dir__))["files"])
    check.run(OUT)
    assert_empty check.errors, check.errors.first(20).join("\n")
  end

  # Every file and folder in data/out/ is on the page, each with its section. A
  # pending file (exports.yml) may be listed before the first data run writes it.
  def test_data_page_covers_every_exported_file
    files = YAML.load_file(File.expand_path("../_data/exports.yml", __dir__))["files"]
    listed = files.reject { |f| f["pending"] && Dir[File.join(OUT, f["path"].gsub(/\{[^}]+\}/, "*"))].empty? }
                  .map { |f| f["path"].split("/").first }
    assert_equal Dir.children(OUT).reject { |c| c.start_with?(".") }.sort, listed.sort
    page = File.read(File.expand_path("../data/index.html", __dir__))
    files.each { |f| assert_includes page, %(include export_file.html id="#{f["id"]}"), f["path"] }
  end
end

# Walks the exported JSON and compares each field with exports.yml.
class ExportCheck
  TYPES = { "string" => [String], "integer" => [Integer], "number" => [Integer, Float],
            "boolean" => [TrueClass, FalseClass], "object" => [Hash], "list" => [Array] }.freeze

  # Each problem once, not once per vote or member.
  def errors
    @errors.uniq
  end

  def initialize(files)
    @errors = []
    @pending = files.select { |f| f["pending"] }.map { |f| f["path"] }
    @docs = files.to_h do |f|
      names = f["fields"].map { |x| x["name"] }
      names.tally.each { |name, n| @errors << "#{f["path"]}: #{name} is listed #{n} times" if n > 1 }
      f["fields"].each do |x|
        @errors << "#{f["path"]}: #{x["name"]} has unknown type #{x["type"].inspect}" unless TYPES.key?(x["type"].to_s.split(" or ").first)
      end
      [f["path"], f["fields"].to_h { |x| [x["name"], x] }]
    end
    @seen = Hash.new { |h, k| h[k] = {} }     # file -> field names found in the data
    @entered = Hash.new { |h, k| h[k] = {} }  # file -> lists and maps with an entry
  end

  # A pending file that isn't in `out` yet is skipped; once it is, it's checked like any other.
  def run(out)
    missing = []
    @docs.each_key do |path|
      found = Dir[File.join(out, path.gsub(/\{[^}]+\}/, "*"))]
      missing << path if found.empty?
      @errors << "#{path}: no file" if found.empty? && !@pending.include?(path)
      found.each { |f| children(JSON.parse(File.read(f)), "", path) }
    end
    @docs.each do |path, fields|
      next if missing.include?(path)

      fields.each do |name, field|
        next if @seen[path][name] || field["optional"] || !@entered[path].fetch(parent(name), parent(name).empty?)

        @errors << "#{path}: #{name} is listed but not in the data"
      end
    end
  end

  private

  # The container a field sits in: "votes" for "votes[].vote_id", "" at the top.
  def parent(name)
    name.include?(".") ? name.sub(/\.[^.]+\z/, "").delete_suffix("[]") : ""
  end

  def children(hash, base, path)
    @entered[path][base.delete_suffix("[]")] = true unless base.empty?
    prefix = base.empty? ? "" : "#{base}."
    map_key = @docs[path].keys.find { |k| k.match?(/\A#{Regexp.escape(prefix)}\{[^}.]+\}\z/) }
    hash.each { |key, value| field(value, map_key || "#{prefix}#{key}", path) }
  end

  def field(value, name, path)
    doc = @docs[path][name]
    return @errors << "#{path}: #{name} is in the data but not listed" unless doc

    @seen[path][name] = true
    type, nullable = doc["type"].split(" or ")
    ok = value.nil? ? nullable == "null" : TYPES.fetch(type, []).any? { |t| value.is_a?(t) }
    @errors << "#{path}: #{name} is #{value.inspect[0, 40]}, not #{doc["type"]}" unless ok
    if doc["same_as"]
      path, name = doc["same_as"].split(" ", 2)
    end
    case value
    when Hash then children(value, name, path)
    when Array then value.each { |item| children(item, "#{name}[]", path) if item.is_a?(Hash) }
    end
  end
end
