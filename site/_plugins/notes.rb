# Site notes: short notices kept by hand in _data/notes.yml (a short week, a
# recess, a schedule change, a new Congress convening), each citing an
# official source. Shown on /notes/, and on the home page until their `until`
# date. Beside them, notes written from the floor data each build (a pro forma
# next sitting, no more sittings this week; SiteNotes.generated), current only.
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
  # A link to a page on this site: one leading slash, not "//host".
  SITE_PATH = %r{\A/(?!/)\S*\z}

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
    if entry.key?("more_url") && !entry["more_url"].to_s.match?(SITE_PATH)
      raise ArgumentError, "#{where}: more_url must be a path on this site, starting with /"
    end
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

  # Notes written from the floor data instead of by hand: for each chamber,
  # whether its next sitting is a pro forma session, and, Monday to Friday,
  # whether it isn't set to meet again this week (Monday to Sunday). `status`
  # is floor_schedule.json's floor_status, from the Clerk's floor summary and
  # senate.gov, which each note cites. Nothing is said about a chamber that
  # convened and hasn't adjourned as of the data, or whose next sitting has
  # no time or a time that has passed (a failed fetch can leave a stale one).
  # Each runs through its next sitting's day and is rewritten on every build,
  # so it never reaches the past list. `now` is the build time, in Eastern.
  GENERATED_SOURCES = {
    "house" => { "source" => "Clerk of the House floor summary", "url" => "https://clerk.house.gov/FloorSummary" },
    "senate" => { "source" => "Senate floor proceedings",
                  "url" => "https://www.senate.gov/legislative/floor_activity_pail.htm" }
  }.freeze
  CHAMBER_NAMES = { "house" => "House", "senate" => "Senate" }.freeze
  PRO_FORMA_URL = "/how/when-congress-meets/#pro-forma"
  # As Yan::Filters (yan_data/filters.rb), kept here so this file loads on its own.
  AP_MONTHS = %w[Jan. Feb. March April May June July Aug. Sept. Oct. Nov. Dec.].freeze

  def generated(status, now)
    return [] unless status.is_a?(Hash)

    now = now.to_time
    today = now.to_date
    sunday = today + ((7 - today.wday) % 7)
    weekday = (1..5).cover?(today.wday)
    %w[senate house].filter_map do |chamber|
      s = status[chamber]
      next unless s.is_a?(Hash) && s["convened_at"].nil? && s["next_convene_at"].is_a?(String)

      next_at = DateTime.iso8601(s["next_convene_at"])
      next if next_at.to_time < now

      day = next_at.to_date
      not_this_week = weekday && day > sunday
      pro_forma = s["next_convene_pro_forma"] == true
      next unless not_this_week || pro_forma

      text = generated_text(CHAMBER_NAMES[chamber], day_label(day), not_this_week, pro_forma)
      note = { "date" => today, "until" => day, "text" => text, "chamber" => chamber, "generated" => true }
      note["more_url"] = PRO_FORMA_URL if pro_forma
      note.merge(GENERATED_SOURCES[chamber])
    rescue Date::Error
      next
    end
  end

  def generated_text(name, day, not_this_week, pro_forma)
    pro_forma_clause = "is a pro forma session, which usually only opens and closes, with no recorded votes."
    if not_this_week && pro_forma
      "The #{name} is not set to meet again this week. Its next sitting, #{day}, #{pro_forma_clause}"
    elsif not_this_week
      "The #{name} is not set to meet again this week. It next meets #{day}."
    else
      "The #{name}'s next sitting, #{day}, #{pro_forma_clause}"
    end
  end

  # "Thursday, Dec. 24": the year is left out, as the sitting is days away.
  def day_label(date) = "#{Date::DAYNAMES[date.wday]}, #{AP_MONTHS[date.month - 1]} #{date.day}"

  class Generator < Jekyll::Generator
    safe true
    # After yan_data.rb's generator (:highest), which sets floor_status.
    priority :high

    def generate(site)
      notes = SiteNotes.split(site.data["notes"], site.time.to_date)
      generated = SiteNotes.generated(site.data["floor_status"], site.time)
      notes["current"] = (generated + notes["current"]).sort_by { |n| [n["date"], n["text"]] }.reverse
      site.data["site_notes"] = notes
    end
  end
end
