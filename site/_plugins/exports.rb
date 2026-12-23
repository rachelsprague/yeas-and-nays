# The exported files described on /data/ (_data/exports/, one file per
# export), in page order:
#
#   site.data["exports_sorted"]  entries by `order`, lowest first
#
# Jekyll loads the folder as a hash of file name (without .yml) to entry.
# site/test/data_test.rb reads the folder the same way (Exports.load). An
# entry whose id isn't its file name, whose order isn't a whole number, or
# with no heading fails the build and names its file; so does an order two
# files share, since the page would then depend on the order files are read in.

require "yaml"

module Exports
  module_function

  def sorted(entries)
    return [] unless entries.is_a?(Hash)

    entries.each do |name, entry|
      raise ArgumentError, "exports/#{name}.yml: id must be #{name}" unless entry.is_a?(Hash) && entry["id"] == name
      raise ArgumentError, "exports/#{name}.yml: order must be a whole number" unless entry["order"].is_a?(Integer)
      raise ArgumentError, "exports/#{name}.yml needs a heading" unless entry["heading"].is_a?(String) && !entry["heading"].strip.empty?
    end
    entries.group_by { |_, entry| entry["order"] }.each do |order, same|
      next if same.size == 1

      raise ArgumentError, "exports/#{same.map(&:first).sort.join('.yml, exports/')}.yml share order #{order}"
    end
    entries.values.sort_by { |entry| entry["order"] }
  end

  # The folder as Jekyll loads it, sorted, for code that runs outside a build.
  def load(dir)
    sorted(Dir[File.join(dir, "*.yml")].to_h { |f| [File.basename(f, ".yml"), YAML.load_file(f)] })
  end

  class Generator < Jekyll::Generator
    safe true

    def generate(site)
      site.data["exports_sorted"] = Exports.sorted(site.data["exports"])
    end
  end
end
