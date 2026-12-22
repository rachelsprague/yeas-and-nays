# What's new entries (_data/whats_new.yml), newest first, for /whats-new/ and
# the /how/ hub:
#
#   site.data["whats_new_sorted"]  entries by date, newest first
#
# Entries with the same date keep the file's order, so the one nearer the
# top of the file comes first: each entry can carry the day it went live,
# with new entries added at the top. A file with only comments loads as
# false or nil, which means no entries; an entry without a date fails the
# build.

require "date"

module WhatsNew
  module_function

  def sorted(entries)
    return [] unless entries.is_a?(Array)

    entries.each_with_index do |entry, i|
      next if entry.is_a?(Hash) && entry["date"].is_a?(Date)

      raise ArgumentError, "whats_new.yml entry #{i + 1} needs a date (YYYY-MM-DD)"
    end
    entries.each_with_index.sort_by { |entry, i| [-entry["date"].jd, i] }.map(&:first)
  end

  class Generator < Jekyll::Generator
    safe true

    def generate(site)
      site.data["whats_new_sorted"] = WhatsNew.sorted(site.data["whats_new"])
    end
  end
end
