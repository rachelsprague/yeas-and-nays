# Part of _plugins/yan_data.rb (which loads every part): policy area pages and related measures.

module Yan
  # "/policy-areas/health/", or nil for an area whose name has no letter or
  # digit to make an address from.
  def self.policy_area_url(area)
    slug = area_slug(area.to_s)
    "/policy-areas/#{slug}/" unless slug.empty?
  end

  # Orders roll calls oldest to newest; chamber and vote ID settle ties, so the
  # order is the same on every build.
  def self.vote_order(v) = [v["vote_date"].to_s, v["vote_time_et"].to_s, v["session"].to_i, v["roll_number"].to_i,
                            v["chamber"].to_s, v["vote_id"].to_s]

  # Each measure's roll calls, newest first, with its policy area: the one on
  # its latest roll call that has one, so a measure CRS moved to another area
  # is filed once, under the area it has now. { measure_key => [area, votes] };
  # measures with no area are left out.
  def self.measure_areas(votes)
    votes.select { |v| measure_key(v) }.group_by { |v| measure_key(v) }.each_with_object({}) do |(key, list), out|
      list = list.sort_by { |v| vote_order(v) }.reverse
      area = list.map { |v| v["policy_area"] }.find { |a| policy_area_url(a) }
      out[key] = [area, list] if area
    end
  end

  # A page per CRS policy area at /policy-areas/{slug}/, listing the measures in
  # it with at least one roll call (Yan.measure_areas), each with all its roll
  # calls: by Congress, newest first, and in each one the measure with the
  # latest roll call first. Votes with no area (nominations, votes that record
  # no bill, bills CRS hasn't assigned yet) have no page. Areas run
  # alphabetically, for the index; areas whose names share a slug share a page,
  # under the name on its latest roll call. "opposed" and "agreed" count its
  # roll calls on which the caucus majorities voted on opposite sides or the
  # same side (Yan.caucus_sides).
  def self.policy_areas(measure_areas)
    measure_areas.values.group_by { |area, _| area_slug(area) }.map do |slug, pairs|
      measures = pairs.map { |area, list| policy_area_measure(list).merge("area" => area) }
      measures.sort_by! { |m| m["sort"] }.reverse!
      congresses = measures.group_by { |m| m["congress"] }.sort_by { |c, _| -c }.map do |c, ms|
        { "congress" => c, "measures" => ms }
      end
      house, senate = %w[house senate].map { |c| measures.sum { |m| m[c] } }
      sides = pairs.flat_map { |_, list| list }.filter_map { |v| caucus_sides(v) }.tally
      area = measures.first["area"]
      measures.each { |m| m.delete("sort"); m.delete("area") }
      { "area" => area, "slug" => slug, "url" => "/policy-areas/#{slug}/",
        "measure_count" => measures.size, "roll_calls" => house + senate,
        "house" => house, "senate" => senate, "congresses" => congresses,
        "opposed" => sides.fetch("opposite", 0), "agreed" => sides.fetch("same", 0) }
    end.sort_by { |a| a["area"].downcase }
  end

  # One measure's row on its policy area page, from its roll calls (newest
  # first): its label and title, its latest roll call, and its roll calls by
  # chamber. "sort" orders rows by that latest roll call.
  def self.policy_area_measure(list)
    latest = list.first
    title = list.map { |v| v["measure_title"] }.find { |t| !t.to_s.strip.empty? }
    counts = list.map { |v| v["chamber"] }.tally
    { "congress" => latest["congress"].to_i, "measure_label" => latest["measure_label"], "title" => title,
      "latest" => latest, "roll_calls" => list.size,
      "house" => counts.fetch("house", 0), "senate" => counts.fetch("senate", 0), "sort" => vote_order(latest) }
  end

  # The vote page's list of other measures in its measure's policy area
  # (v["policy_area_page"]): up to `limit` rows of that area's page
  # (Yan.policy_areas, by slug) from the vote's Congress, newest latest roll
  # call first, leaving out the vote's own measure. nil when the vote has no
  # area or the area has no other measure in that Congress.
  def self.related_measures(v, areas_by_slug, limit = 5)
    area = areas_by_slug[area_slug(v.dig("policy_area_page", "area").to_s)] or return nil
    congress = area["congresses"].find { |c| c["congress"] == v["congress"].to_i } or return nil
    own = measure_key(v)
    measures = congress["measures"].reject { |m| measure_key(m["latest"]) == own }.first(limit)
    return nil if measures.empty?

    { "area" => area["area"], "url" => area["url"], "measures" => measures }
  end

  # ---- Bill pages ----
end
