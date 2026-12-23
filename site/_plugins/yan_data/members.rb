# Part of _plugins/yan_data.rb (which loads every part): member names, seats, service, leaders, bios, bill lists and accounts.

module Yan
  # One Congress's bills from a member's sponsored or cosponsored lists (one group per
  # fetched Congress), or nil when that Congress's list hasn't been fetched. Files exported
  # before the lists were grouped hold one Congress's bills as a plain list, returned as is,
  # so a site build between this change and the next export still shows them.
  def self.congress_bills(lists, congress)
    return lists unless lists&.first&.key?("bills")

    group = lists.find { |l| l["congress"].to_i == congress.to_i }
    group && group["bills"]
  end

  # The other Congresses' groups ({ "congress", "bills" }), newest first; none for an
  # ungrouped list.
  def self.earlier_congress_bills(lists, congress)
    return [] unless lists&.first&.key?("bills")

    lists.reject { |l| l["congress"].to_i == congress.to_i }.sort_by { |l| -l["congress"].to_i }
  end

  def self.member_name(m)
    m["official_full_name"] || [m["first_name"], m["last_name"]].compact.join(" ")
  end

  # First letters of the first and last name ("JD"), shown when a member has no portrait.
  def self.initials(m)
    "#{m["first_name"].to_s[0]}#{m["last_name"].to_s[0]}"
  end

  # "KY-4" for House, "KY" for Senate and at-large House seats.
  def self.seat(m)
    m["chamber"] == "house" && m["district"].to_i.positive? ? "#{m["state"]}-#{m["district"]}" : m["state"]
  end

  # "Kentucky, 4th District", "Wyoming, At Large", "Kentucky" (Senate).
  def self.where(m)
    state = STATE_NAMES.fetch(m["state"], m["state"])
    return state unless m["chamber"] == "house"

    d = m["district"].to_i
    d.positive? ? "#{state}, #{Filters.ordinal(d)} District" : "#{state}, At Large"
  end

  ORDINAL_WORDS = %w[first second third fourth fifth sixth seventh eighth ninth].freeze

  # The member page's service line, from every term congress-legislators lists:
  # "Serving a third term in the House; first term began in 2021." or, for a
  # former member, "Served 3 terms in the House; ...", plus "Also served in the Senate,
  # 2013–2019." Nil without term data. Ordinals are spelled out through ninth (AP style).
  def self.service_line(m)
    terms = m["chamber_terms"].to_i
    return nil unless terms.positive? && m["chamber_first_term_start"]

    chamber, other = m["chamber"] == "senate" ? %w[Senate House] : %w[House Senate]
    line = if m["is_current"]
             nth = ORDINAL_WORDS[terms - 1] || Filters.ordinal(terms)
             article = nth.start_with?("eighth", "8", "11", "18") ? "an" : "a"
             "Serving #{article} #{nth} term in the #{chamber}"
           else
             "Served #{terms} #{terms == 1 ? "term" : "terms"} in the #{chamber}"
           end
    # The year only: a term filled by special election starts with its Congress, before
    # the member took office.
    line += "; first term began in #{m["chamber_first_term_start"].to_s[0, 4]}."
    from, to = m["other_chamber_from_year"], m["other_chamber_to_year"]
    line += " Also served in the #{other}, #{from == to ? from : "#{from}–#{to}"}." if from && to
    line
  end

  # The posts the home page lists for each chamber, in order: congress-legislators' title,
  # then the shorter label shown under the chamber's name. Party conference posts are
  # listed on member pages only.
  LEADER_POSTS = {
    "house" => [["Speaker of the House", "Speaker"], ["House Majority Leader", "Majority leader"],
                ["House Minority Leader", "Minority leader"], ["House Majority Whip", "Majority whip"],
                ["House Minority Whip", "Minority whip"]],
    "senate" => [["President Pro Tempore of the Senate", "President pro tempore"],
                 ["Senate Majority Leader", "Majority leader"], ["Senate Minority Leader", "Minority leader"],
                 ["Senate Majority Whip", "Majority whip"], ["Senate Minority Whip", "Minority whip"]]
  }.freeze

  # The home page's leadership module: per chamber (House, then Senate), each post in
  # LEADER_POSTS someone holds now, with the member. A post no one holds (at the start of a
  # Congress, before the source lists the new holders) is left out, as is a chamber with
  # none. Nil when no one holds any.
  def self.chamber_leaders(members)
    holders = {}
    members.each do |m|
      (m["leadership_roles"] || []).each { |r| holders[[r["chamber"], r["title"]]] ||= m }
    end
    chambers = LEADER_POSTS.filter_map do |chamber, posts|
      rows = posts.filter_map do |title, label|
        m = holders[[chamber, title]]
        m && { "label" => label, "member" => m }
      end
      rows.empty? ? nil : { "chamber" => chamber, "name" => CHAMBER_NAMES[chamber], "rows" => rows }
    end
    chambers.empty? ? nil : chambers
  end

  # A Congressional Directory biography for the member page: the opening as a sentence
  # ("Of Oakland, CA; born in ..."), the labeled fields as rows, and the edition's GovInfo
  # page for the credit line. Nil without one.
  def self.member_bio(bio)
    return nil unless bio && bio["opening"]

    rows = [["Education", bio["education"]], ["Career", bio["professional_history"]],
            ["Military service", bio["military_service"]]].select { |_, text| text }
    { "opening" => "#{bio["opening"][0].upcase}#{bio["opening"][1..]}.",
      "rows" => rows.map { |label, text| { "label" => label, "text" => text } },
      "date_issued" => bio["date_issued"],
      "source_url" => "https://www.govinfo.gov/app/details/#{bio["edition"]}" }
  end

  # Official social media accounts, in one fixed order for every member.
  # "icon" names the mark in _includes/account_icon.html.
  ACCOUNTS = [["x_url", "X", "x"], ["facebook_url", "Facebook", "facebook"], ["instagram_url", "Instagram", "instagram"],
              ["youtube_url", "YouTube", "youtube"], ["mastodon_url", "Mastodon", "mastodon"],
              ["bluesky_url", "Bluesky", "bluesky"]].freeze

  def self.accounts(m)
    ACCOUNTS.filter_map { |key, label, icon| m[key] && { "label" => label, "url" => m[key], "icon" => icon } }
  end

  # Member fields that hold links, website first (website_label reads it).
  MEMBER_LINKS = ["website_url", "contact_form_url", *ACCOUNTS.map(&:first)].freeze

  # "https://www.example.house.gov/" -> "example.house.gov"
  def self.website_label(url)
    url && url.sub(%r{\Ahttps?://(www\.)?}, "").chomp("/")
  end
end
