# What's new entries (_data/whats_new/, one file per entry), newest first,
# for /whats-new/ and the /how/ hub:
#
#   site.data["whats_new_sorted"]  entries by date, newest first
#
# Jekyll loads the folder as a hash of file name (without .yml) to entry.
# Entries with the same date show the highest `order` first (an entry
# without one counts as 0), then by file name, so the list doesn't depend
# on the order files are read in. A folder with no files means no entries;
# an entry without a date, or with an order that isn't a whole number,
# fails the build and names its file.

require "date"

module WhatsNew
  module_function

  def sorted(entries)
    return [] unless entries.is_a?(Hash)

    entries.each do |name, entry|
      unless entry.is_a?(Hash) && entry["date"].is_a?(Date)
        raise ArgumentError, "whats_new/#{name}.yml needs a date (YYYY-MM-DD)"
      end
      next if entry.fetch("order", 0).is_a?(Integer)

      raise ArgumentError, "whats_new/#{name}.yml: order must be a whole number"
    end
    entries.sort_by { |name, entry| [-entry["date"].jd, -entry.fetch("order", 0), name] }.map(&:last)
  end

  class Generator < Jekyll::Generator
    safe true

    def generate(site)
      site.data["whats_new_sorted"] = WhatsNew.sorted(site.data["whats_new"])
    end
  end
end
