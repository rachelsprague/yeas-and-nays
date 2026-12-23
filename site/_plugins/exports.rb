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
# So does a file in the folder other than a .yml or the README (Jekyll would
# also read a .yaml or .json file, which the data checks would skip), and a
# build with no export files at all, which would leave /data/ with no sections.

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

  # Fails on a file or folder in `dir` other than the .yml files and README.md.
  def check_folder(dir)
    others = Dir.children(dir).reject { |c| c == "README.md" || (c.end_with?(".yml") && File.file?(File.join(dir, c))) }
    return if others.empty?

    raise ArgumentError, "exports/ holds only .yml files and README.md, not #{others.sort.join(', ')}"
  end

  # The folder as Jekyll loads it, sorted, for code that runs outside a build.
  def load(dir)
    check_folder(dir)
    sorted(Dir[File.join(dir, "*.yml")].to_h { |f| [File.basename(f, ".yml"), YAML.load_file(f)] })
  end

  class Generator < Jekyll::Generator
    safe true

    def generate(site)
      dir = site.in_source_dir(site.config["data_dir"], "exports")
      none = "#{site.config["data_dir"]}/exports/ has no export files for /data/"
      raise ArgumentError, none unless File.directory?(dir)

      Exports.check_folder(dir)
      entries = Exports.sorted(site.data["exports"])
      raise ArgumentError, none if entries.empty?

      site.data["exports_sorted"] = entries
    end
  end
end
