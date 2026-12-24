# Part of _plugins/yan_data.rb (which loads every part): the vote pages' "Write to
# your members" tool (_includes/write_members.html, assets/js/write-members.js).
#
# The tool fills a letter with facts from the record only (STYLE.md, the one
# exception to "no calls to action"): which roll call, its question and measure,
# the member's recorded vote, the result and the official source. The reader
# writes the message. The browser does the ZIP code lookup and builds the letter;
# nothing is sent or stored.

module Yan
  # Every member in office now with a vote on the floor, for the ZIP code lookup's
  # seats: {"house" => {"KY-4" => member}, "senate" => {"KY" => [member, member]}}.
  # Each has its official contact form, else its official website (House members'
  # records rarely list a form), and its office phone. "places" names every House
  # seat and state on the district map (its "districts"), vacant seats too:
  # {"house" => {"KY-4" => "Kentucky's 4th District"}, "senate" => {"KY" => "Kentucky"}}.
  def self.contacts(members, districts = [])
    current = members.select { |m| m["is_current"] && m["is_voting_member"] != false }
    house, senate = current.partition { |m| m["chamber"] == "house" }
    {
      "places" => {
        "house" => districts.to_h do |d|
          s = { "chamber" => "house", "state" => d["state"], "district" => d["district"] }
          [seat(s), constituent_of(s)]
        end,
        "senate" => districts.map { |d| d["state"] }.uniq.sort.to_h { |s| [s, STATE_NAMES.fetch(s, s)] },
      },
      "house" => house.sort_by { |m| m["bioguide_id"] }.to_h { |m| [seat(m), contact(m)] },
      "senate" => senate.sort_by { |m| [m["last_name"].to_s, m["first_name"].to_s, m["bioguide_id"]] }
                        .group_by { |m| m["state"] }.transform_values { |ms| ms.map { |m| contact(m) } }
                        .sort.to_h,
    }
  end

  def self.contact(m)
    form = web_url(m["contact_form_url"])
    site = web_url(m["website_url"])
    {
      "id" => m["bioguide_id"],
      "name" => member_name(m),
      "code" => "#{m["party"]}-#{seat(m)}",
      "salutation" => "#{m["chamber"] == "senate" ? "Senator" : "Representative"} #{m["last_name"]}",
      "constituent" => constituent_of(m),
      "url" => member_url(m["bioguide_id"]),
      "contact_url" => form || site,
      "contact_kind" => form ? "form" : (site && "website"),
      "phone" => m["phone"],
      "phone_tel" => m["phone_tel"],
    }.compact
  end

  # Where the letter's writer lives, for "I am a constituent in …": "Kentucky's
  # 4th District", "Wyoming's at-large district", "Kentucky" (Senate).
  def self.constituent_of(m)
    state = STATE_NAMES.fetch(m["state"], m["state"])
    return state unless m["chamber"] == "house"

    d = m["district"].to_i
    "#{state}'s #{d.positive? ? "#{Filters.ordinal(d)} District" : "at-large district"}"
  end

  # The vote's facts for the letter, from the same fields the page shows:
  # "House roll call 317 (119th Congress, session 2), held Nov. 10, 2026: On
  # Passage · H.R. 1: An Act to …" (the question, its measure as the kicker shows
  # it, and the official title as the heading shows it), the result and the
  # official record.
  def self.letter_facts(v)
    question = v["question"].to_s.strip
    label = v["measure_label"].to_s.strip
    subject = question
    subject += " · #{label}" unless label.empty? || question.include?(label)
    title = [v["measure_title"], v["vote_title"]].map { |t| t.to_s.strip }.find { |t| !t.empty? }
    subject += ": #{title}" if title && title != question
    {
      "chamber" => v["chamber"],
      "chamber_word" => v["chamber"] == "senate" ? "Senate" : "House",
      "about" => "#{CHAMBER_NAMES[v["chamber"]]} roll call #{v["roll_number"]} " \
                 "(#{Filters.ordinal(v["congress"].to_i)} Congress, session #{v["session"]}), " \
                 "held #{Filters.ap_date(v["vote_date"])}: #{subject}",
      "result" => v["result_label"],
      "source" => web_url(v["source_url"]),
    }.compact
  end
end
