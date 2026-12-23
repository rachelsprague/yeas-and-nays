# Part of _plugins/yan_data.rb (which loads every part): committee pages and members' committee lists.

module Yan
  # One committee's (or subcommittee's) members split by side, each side by rank as
  # listed, with each member's display fields. An ID members.json doesn't have
  # (dbt tests that every one resolves) is left out rather than shown nameless.
  def self.committee_sides(list, members_by_id)
    rows = (list || []).filter_map do |a|
      m = members_by_id[a["bioguide_id"]]
      m && { "member" => m, "title" => a["title"], "side" => a["side"], "rank" => a["rank"] }
    end
    %w[majority minority].to_h do |side|
      [side, rows.select { |r| r["side"] == side }
                 .sort_by { |r| [r["rank"] || Float::INFINITY, r["member"]["last_name"].to_s, r["member"]["bioguide_id"].to_s] }]
    end
  end

  # committees.json's committees, prepared for /committees/ and a page each:
  # url, chamber name, checked links, and members (and each subcommittee's)
  # by side with their member records.
  def self.committees_view(committees, members_by_id)
    (committees || []).map do |c|
      url = committee_url(c["committee_id"])
      subs = (c["subcommittees"] || []).map do |s|
        { "committee_id" => subcommittee_anchor(s["committee_id"], c["committee_id"]), "name" => s["name"],
          "url" => "#{url}##{s["committee_id"]}", "sides" => committee_sides(s["members"], members_by_id) }
      end
      # "url" becomes the page's own path; the committee's website is "official_url".
      { "committee_id" => c["committee_id"], "name" => c["name"], "chamber" => c["chamber"],
        "chamber_name" => COMMITTEE_CHAMBERS.fetch(c["chamber"]), "url" => url,
        "official_url" => web_url(c["url"]), "minority_url" => web_url(c["minority_url"]),
        "jurisdiction" => c["jurisdiction"], "jurisdiction_source" => web_url(c["jurisdiction_source"]),
        "sides" => committee_sides(c["members"], members_by_id), "subcommittees" => subs }
    end
  end

  # A member file's committees (each committee followed by the member's
  # subcommittees on it) grouped by committee for the profile: the committee's
  # name, page and the member's title there, then the subcommittees. A
  # subcommittee whose committee the member isn't listed on still gets its
  # committee's heading, without a title. Links only to pages and sections
  # that exist (`pages` is committees_view's, by committee ID).
  def self.member_committees(list, pages)
    groups = {}
    (list || []).each do |a|
      parent = a["parent_committee_id"]
      key = parent || a["committee_id"]
      g = groups[key] ||= { "committee_id" => key, "name" => parent ? a["parent_name"] : a["name"],
                            "url" => pages[key] && pages[key]["url"], "title" => nil, "subcommittees" => [] }
      if parent
        # Only a subcommittee its committee's page lists (IDs checked there) gets a link.
        sub = pages[key] && pages[key]["subcommittees"].find { |s| s["committee_id"] == a["committee_id"] }
        g["subcommittees"] << { "name" => a["name"], "title" => a["title"], "url" => sub && sub["url"] }
      else
        g["name"] = a["name"]
        g["title"] = a["title"]
      end
    end
    groups.values
  end
end
