# Site notes: short notices kept by hand in _data/notes.yml (a short week, a
# recess, a schedule change, a new Congress convening), each citing an
# official source. Shown on /notes/, and on the home page until their `until`
# date.
#
#   site.data["site_notes"]  { "current" => [...], "past" => [...] }, newest first
#
# The site is rebuilt every hour, so a note leaves the current list the day
# after its `until` date with no other change. A malformed entry fails the
# build, so a note can't go up without its source.

require "date"

module SiteNotes
  CHAMBERS = %w[house senate].freeze
  REQUIRED = %w[date until text source url].freeze
  URL = %r{\Ahttps://[^/\s?#]+}

  module_function

  # Checks each entry and splits them into current (until on or after today)
  # and past, each newest first by date. A file with only comments loads as
  # false or nil, which means no notes.
  def split(entries, today)
    entries ||= []
    raise ArgumentError, "notes.yml must be a list" unless entries.is_a?(Array)

    notes = entries.each_with_index.map { |entry, i| check(entry, i) }
    current, past = notes.partition { |n| n["until"] >= today }
    order = ->(list) { list.sort_by { |n| [n["date"], n["text"]] }.reverse }
    { "current" => order.call(current), "past" => order.call(past) }
  end

  def check(entry, index)
    where = "notes.yml entry #{index + 1}"
    raise ArgumentError, "#{where} must be a mapping" unless entry.is_a?(Hash)

    missing = REQUIRED.reject { |k| present?(entry[k]) }
    raise ArgumentError, "#{where} is missing #{missing.join(", ")}" unless missing.empty?

    %w[date until].each do |k|
      raise ArgumentError, "#{where}: #{k} must be a date (YYYY-MM-DD)" unless entry[k].is_a?(Date)
    end
    raise ArgumentError, "#{where}: until is before date" if entry["until"] < entry["date"]
    raise ArgumentError, "#{where}: url must be an https:// link" unless entry["url"].to_s.match?(URL)
    # A blank chamber line means both chambers, as leaving it out does.
    entry = entry.reject { |k, v| k == "chamber" && !present?(v) }
    if entry.key?("chamber") && !CHAMBERS.include?(entry["chamber"])
      raise ArgumentError, "#{where}: chamber must be house or senate (leave it out for both)"
    end

    entry
  end

  def present?(value)
    !value.nil? && !value.to_s.strip.empty?
  end

  class Generator < Jekyll::Generator
    safe true
    priority :high

    def generate(site)
      site.data["site_notes"] = SiteNotes.split(site.data["notes"], site.time.to_date)
    end
  end
end
