# What Yan::Generator's steps share while one build runs: the site, the export's
# folder and the lists each step reads or adds to. A step takes the context, fills
# in the fields it owns (each is set by one step, listed in generate's order) and
# writes its own site.data[...] keys.
module Yan
  class Context
    attr_reader :site, :meta, :members, :votes, :votes_by_id
    # Set by the steps, in this order.
    attr_accessor :by_id,                                  # members
                  :views, :vote_pages, :positions_by_member, # vote pages
                  :measure_areas, :area_slugs,
                  :resolutions, :committees, :committees_by_id,
                  :district_map, :schedule, :hearings

    def initialize(site)
      @site = site
      @dir = File.expand_path(site.config.fetch("yan_data", "../data/out"), site.source)
      @meta = read("meta.json")
      @members = read("members.json")["members"]
      @votes = read("votes.json")["votes"]
      @votes_by_id = @votes.to_h { |v| [v["vote_id"], v] }
    end

    def read(path)
      JSON.parse(File.read(File.join(@dir, path)))
    end

    # The export's file, or nil until the pipeline first writes it.
    def read_optional(path)
      File.exist?(File.join(@dir, path)) ? read(path) : nil
    end
  end
end
