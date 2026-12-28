# Part of _plugins/yan_data.rb (which loads every part): the generated page classes.

module Yan
  # Longest bill page <title> or card title in characters, before " · Yeas & Nays" is added.
  BILL_TITLE_MAX = 60

  # Words a cut never ends on (the same list as STYLE.md's rule for post titles).
  CLIP_SMALL_WORDS = %w[of to the and for a in on by with or].freeze

  # text cut at the last word boundary within max characters, with an ellipsis; text that
  # already fits is returned as is. A cut also drops trailing small words (CLIP_SMALL_WORDS),
  # unless that would leave nothing but small words.
  def self.clip(text, max)
    text = text.to_s.strip
    return text if text.length <= max
    cut = text[0, max - 1]
    cut = cut.sub(/\s+\S*\z/, "") if text[max - 1] =~ /\S/ && cut =~ /\s/
    cut = cut.sub(/[\s,;:.\-–—]+\z/, "")
    loop do
      # Only a whole word after whitespace counts, so "Medicare-for-All" is never split.
      shorter = cut.sub(/\s+(\S+)\z/) { CLIP_SMALL_WORDS.include?($1.downcase) ? "" : $& }
      break if shorter == cut || shorter.empty?
      cut = shorter.sub(/[\s,;:.\-–—]+\z/, "")
    end
    "#{cut}…"
  end

  class VotePage < Jekyll::PageWithoutAFile
    def initialize(site, view, rows)
      vote = view["vote"]
      super(site, site.source, vote["url"], "index.html")
      data.merge!(view)
      data["layout"] = "vote"
      data["title"] = "#{CHAMBER_NAMES[vote["chamber"]]} roll call #{vote["roll_number"]}, #{vote["vote_date"]}"
      # Link cards lead with the official title, as the page's heading does (vote_title.html).
      # Same fallback as there: blank and whitespace-only titles are skipped.
      data["og_title"] = [vote["measure_title"], vote["vote_title"], vote["question"]].map { |t| t.to_s.strip }.find { |t| !t.empty? }
      data["description"] = Yan.vote_description(view)
      card = "#{site.config.fetch("yan_cards", "assets/cards")}/#{vote["vote_id"]}.png"
      if File.exist?(File.join(site.source, card))
        data["og_image"] = "/#{card}"
        data["og_image_alt"] = "#{data["og_title"]}: #{data["description"]}"
      end
      data["nav"] = "votes"
      data["rows"] = rows
      data["states"] = rows.map { |r| r["state"] }.uniq.sort
      # Record order: Yea, Nay, Present, Not Voting (candidates first in a Speaker election).
      data["position_options"] = view["tally"].map { |t| t["label"] } & rows.map { |r| r["position"] }
    end
  end

  class MemberPage < Jekyll::PageWithoutAFile
    def initialize(site, member, bills)
      super(site, site.source, member["url"], "index.html")
      data.merge!(bills)
      data["layout"] = "member"
      data["title"] = member["name"]
      data["nav"] = "members"
      data["member"] = member
    end
  end

  class CommitteePage < Jekyll::PageWithoutAFile
    def initialize(site, committee)
      super(site, site.source, committee["url"], "index.html")
      data["layout"] = "committee"
      data["title"] = committee["name"]
      what = committee["subcommittees"].empty? ? "Members" : "Members and subcommittees"
      data["description"] = "#{what} of the #{committee["name"]}, as published by congress-legislators."
      data["nav"] = "members"
      data["committee"] = committee
    end
  end

  # /policy-areas/{slug}/ (Yan.policy_areas).
  class PolicyAreaPage < Jekyll::PageWithoutAFile
    def initialize(site, area)
      super(site, site.source, area["url"], "index.html")
      data["layout"] = "policy_area"
      data["title"] = area["area"]
      data["description"] = "Measures in the policy area #{area["area"]}, as assigned by the Congressional Research Service, " \
                            "with their recorded votes in the House and Senate."
      data["nav"] = "explore"
      data["area"] = area
    end
  end

  # /bills/{congress}/{type}-{number}/ (Yan.bill_page).
  class BillPage < Jekyll::PageWithoutAFile
    def initialize(site, bill)
      super(site, site.source, bill["url"], "index.html")
      data["layout"] = "bill"
      # Official titles can run past 400 characters, which search results and tabs cut off. The
      # <title> and card title are shortened (never reworded); the page's h1 keeps the full title.
      data["title"] = bill["title"] ? Yan.clip("#{bill["label"]}: #{bill["title"]}", BILL_TITLE_MAX) : bill["label"]
      data["og_title"] = bill["title"] ? Yan.clip(bill["title"], BILL_TITLE_MAX) : bill["label"]
      data["description"] = "Every recorded vote on #{bill["label"]} in the House and Senate, with its sponsor, " \
                            "latest action, path and Congressional Research Service summary."
      data["nav"] = "votes"
      data["bill"] = bill
    end
  end

  # /how/dictionary/{key}/ (Yan.dictionary): one floor term, so a search for it
  # finds its definition ahead of the many votes that use the word.
  class DictionaryTermPage < Jekyll::PageWithoutAFile
    def initialize(site, entry)
      super(site, site.source, entry["url"], "index.html")
      data["layout"] = "dictionary_term"
      data["title"] = "#{entry["term"]}: Dictionary of floor terms"
      data["og_title"] = entry["term"]
      data["description"] = entry["definition"].to_s.strip
      data["search_type"] = "How it works"
      data["nav"] = "how"
      data["entry"] = entry
    end
  end

  # /activity/rollcalls.json (Yan.activity_votes), as plain JSON with no layout.
  class ActivityVotesFile < Jekyll::PageWithoutAFile
    def initialize(site, rows)
      super(site, site.source, "activity", "rollcalls.json")
      self.content = JSON.generate({ "votes" => rows })
      data["layout"] = nil
      data["sitemap"] = false
      # Titles are data: a "{{" in one must not run as Liquid.
      data["render_with_liquid"] = false
    end
  end

  # /assets/data/contacts.json (Yan.contacts), as plain JSON with no layout.
  class ContactsFile < Jekyll::PageWithoutAFile
    def initialize(site, contacts)
      super(site, site.source, "assets/data", "contacts.json")
      self.content = JSON.generate(contacts)
      data["layout"] = nil
      data["sitemap"] = false
      data["render_with_liquid"] = false
    end
  end
end
