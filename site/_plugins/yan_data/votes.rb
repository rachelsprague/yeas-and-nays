# Part of _plugins/yan_data.rb (which loads every part): a vote's positions, result and page view.
# Needs senate_floor.rb loaded first, for a constant built from one of its own.

require_relative "senate_floor"

module Yan
  # Mirrors transform/macros/normalize_position.sql.
  def self.position_kind(raw)
    case raw
    when "Yea", "Aye", "Guilty" then "yes"
    when "Nay", "No", "Not Guilty" then "no"
    when /\APresent/ then "present"
    when "Not Voting" then "not_voting"
    else "other"
    end
  end

  # Legend mark for a position: Yea solid, Nay striped, Not Voting open box.
  MARKS = { "yes" => "yea", "no" => "nay", "present" => "present", "not_voting" => "nv" }.freeze

  # The House records a bare "Passed", "Failed" or "Agreed to", which on its
  # own reads as the fate of the measure. Tie it to the question voted on:
  # "Motion to Refer: Passed". Senate results already name their subject
  # ("Motion to Proceed Agreed to", "Nomination Confirmed").
  BARE_RESULTS = ["Passed", "Failed", "Agreed to"].freeze

  # A Speaker election's result is the Clerk's short name for the top
  # candidate ("Johnson (LA)"), recorded even on a ballot that elects no one,
  # so it reads "Most votes: Mike Johnson (R-LA-4)" when the member is known.
  def self.result_label(v, members_by_id = {})
    if (m = members_by_id[v["result_bioguide_id"]])
      return "Most votes: #{member_name(m)} (#{m["party"]}-#{seat(m)})"
    end
    return v["result"] unless BARE_RESULTS.include?(v["result"])

    "#{v["question"].sub(/\AOn (the )?/, "")}: #{v["result"]}"
  end

  # A vote page's description (meta and link-card text): "House roll call
  # 317, Nov. 10, 2026. Motion to Refer: Passed, 211 Yea · 204 Nay · 18 Not
  # Voting." Present and Not Voting only when nonzero, and a tie the Vice
  # President broke named after the tally, as in bot posts.
  def self.vote_description(view)
    v = view["vote"]
    tally = view["tally"].select { |t| t["count"].positive? || %w[yea nay].include?(t["mark"]) }
                         .map { |t| "#{t["count"]} #{t["label"]}" }
    unless v["tie_breaker_by"].to_s.empty? || v["tie_breaker_vote"].to_s.empty?
      tally << "Vice President voted #{v["tie_breaker_vote"]} to break the tie"
    end
    tally = tally.join(" · ")
    "#{CHAMBER_NAMES[v["chamber"]]} roll call #{v["roll_number"]}, #{Filters.ap_date(v["vote_date"])}. " \
      "#{v["result_label"]}, #{tally}."
  end

  # The words this vote recorded for yes and no: Yea/Nay, Aye/No or Guilty/Not Guilty.
  def self.words(positions)
    seen = positions.values.uniq
    yes = (%w[Aye Guilty] & seen).first || "Yea"
    no = { "Aye" => "No", "Guilty" => "Not Guilty" }.fetch(yes, "Nay")
    { "yes" => yes, "no" => no }
  end

  GRID_COLS = 25 # squares per row on vote pages, the same in both chambers so their sizes compare
  GRID_PITCH = 12 # px from one square to the next: a 10px square and a 2px gap
  # The status board's Senate screens: narrower rows, so the two largest parties'
  # blocks sit side by side and the squares can be larger than the House's on a
  # TV. 14 fits a party of up to 56 in four rows.
  BOARD_SENATE_GRID_COLS = 14

  # One square per member, a block per party: Yea, then Nay, Present and Not
  # voting, filled row by row, cols squares to a row. Each run of one position is
  # a group the include draws with that position's mark; x and y are the square's
  # top-left corner.
  def self.party_grid(by_party, words, cols = GRID_COLS)
    by_party.map do |p|
      i = 0
      runs = [["yea", words["yes"], p["yes"]], ["nay", words["no"], p["no"]],
              ["present", "Present", p["present"]], ["nv", "Not Voting", p["not_voting"]]].filter_map do |mark, label, n|
        next if n.zero?
        cells = Array.new(n) do
          cell = { "x" => (i % cols) * GRID_PITCH, "y" => (i / cols) * GRID_PITCH }
          i += 1
          cell
        end
        { "mark" => mark, "label" => label, "count" => n, "cells" => cells }
      end
      rows = (i + cols - 1) / cols
      { "party" => p["party"], "name" => p["name"], "runs" => runs,
        "width" => [i, cols].min * GRID_PITCH - 2, "height" => rows * GRID_PITCH - 2 }
    end.reject { |g| g["runs"].empty? }
  end

  # The steps on a measure's path (src/yan/export/bill_path.py) and their
  # links into /how/bills/. Only known statuses and anchors pass; a date that
  # isn't an ISO date is left out rather than stopping the build.
  PATH_STATUSES = %w[done failed skipped in_progress upcoming].freeze
  PATH_ANCHORS = %w[introduced committee first-chamber second-chamber differences president override].freeze
  # How the Senate passed it without a roll call, on that step only (senate_floor_actions).
  PATH_METHODS = SENATE_METHODS.keys.freeze

  def self.bill_path_view(path)
    steps = path.is_a?(Hash) && path["steps"]
    return nil unless steps.is_a?(Array) && !steps.empty?

    view = steps.filter_map do |s|
      next unless s.is_a?(Hash) && PATH_STATUSES.include?(s["status"]) && s["label"].is_a?(String)

      { "label" => s["label"], "status" => s["status"], "current" => s["current"] == true,
        "date" => (s["date"] if s["date"].is_a?(String) && s["date"].match?(/\A\d{4}-\d{2}-\d{2}\z/)),
        "anchor" => (s["anchor"] if PATH_ANCHORS.include?(s["anchor"])),
        "method" => (s["method"] if PATH_METHODS.include?(s["method"])) }
    end
    view.empty? ? nil : view
  end

  # The measure a vote is on, for grouping the roll calls on it: a bill or
  # resolution by Congress, type and number, or a nomination by its PN number.
  # nil for votes on no measure (a quorum call, the Speaker election, a motion
  # to adjourn).
  def self.measure_key(v)
    if v["bill_type"] && v["bill_number"]
      [v["congress"].to_i, v["bill_type"].to_s, v["bill_number"].to_s]
    elsif v["measure_number"].to_s.match?(/\APN\d/)
      [v["congress"].to_i, v["measure_number"].to_s]
    end
  end

  # Every roll call on a measure, both chambers, procedural votes included,
  # for the vote pages' "Roll calls on" table: { vote_id => rows }, the same
  # rows for each vote on the measure, which marks its own. Measures with one
  # roll call have none. Rows run in date order, then by chamber and roll
  # number (the official sequence; recorded times can run out of it). Each
  # row's party split is Yea–Nay by party as of the vote, as in bot posts
  # (STYLE.md): D and R, and I only when an independent voted Yea or Nay.
  def self.measure_votes(votes, views)
    votes.group_by { |v| measure_key(v) }.each_with_object({}) do |(key, list), out|
      next if key.nil? || list.size < 2

      rows = measure_rows(list, views)
      counts = rows.map { |r| r["chamber"] }.tally
      group = { "rows" => rows, "house" => counts.fetch("House", 0), "senate" => counts.fetch("Senate", 0) }
      list.each { |v| out[v["vote_id"]] = group }
    end
  end

  # One measure's roll calls as rows of the "Roll calls on" table (Yan.measure_votes).
  def self.measure_rows(list, views)
    list.sort_by { |v| [v["vote_date"].to_s, v["chamber"].to_s, v["session"].to_i, v["roll_number"].to_i] }.map do |v|
      by_party = views.dig(v["vote_id"], "by_party") || []
      split = by_party.filter_map do |p|
        "#{p["party"]} #{p["yes"]}–#{p["no"]}" if p["party"] != "I" || (p["yes"] + p["no"]).positive?
      end
      amendment = v["amendment_number"].to_s.strip
      amendment = "Amendment #{amendment}" if amendment.match?(/\A\d+\z/)
      # The party split leaves out the tie-breaking vote, so the row names it, as the vote page does.
      tie = "The #{v["tie_breaker_by"]} voted #{v["tie_breaker_vote"]} to break the tie." unless
        v["tie_breaker_by"].to_s.empty? || v["tie_breaker_vote"].to_s.empty?
      { "vote_id" => v["vote_id"], "url" => v["url"], "date" => v["vote_date"], "chamber" => CHAMBER_NAMES[v["chamber"]],
        "question" => v["question"], "amendment" => (amendment unless amendment.empty?),
        "result" => v["result"], "tie" => tie, "split" => split.join(" · ") }
    end
  end

  # A CRS summary as the vote page shows it, or nil when it has no text
  # (only tags, whitespace or the invisible text of BLANK_CHAR), which reads as no
  # summary. A version date that isn't an ISO date, or a blank version
  # label, is left out rather than stopping the build.
  def self.summary_view(s)
    return nil unless s.is_a?(Hash) && (html = summary_html(s["html"]))
    return nil if blank_html?(html)

    date = begin
      Date.iso8601(s["version_date"]) if s["version_date"].is_a?(String)
    rescue Date::Error
      nil
    end
    version = s["version"].gsub(/\A[[:space:]]+|[[:space:]]+\z/, "") if s["version"].is_a?(String)
    s.merge("html" => html, "version" => (version unless version.to_s.empty?), "version_date" => date)
  end

  # Members by id with the party, caucus and seat they had on the vote's date.
  # The vote file lists only those whose latest differ; older files list none.
  def self.members_as_of(doc, members_by_id)
    (doc["members_as_of_vote"] || {}).each_with_object(members_by_id.dup) do |(id, as_of), h|
      m = (h[id] || {}).merge(as_of)
      h[id] = m.merge("seat" => seat(m))
    end
  end

  # Changes to a vote's official record (yan.export.corrections), oldest first, as
  # labeled old -> new pairs: the result and counts in the tally's order and words,
  # then each member whose position changed, by name. A member missing from one
  # version reads "Not listed"; one not in the member data is listed last by ID,
  # with no link. Files from before corrections were kept have none.
  def self.corrections_view(doc, members_by_id, words)
    labels = { "result" => "Result", "yea_count" => words["yes"], "nay_count" => words["no"],
               "present_count" => "Present", "not_voting_count" => "Not Voting" }
    (doc["corrections"] || []).map do |c|
      fields = labels.filter_map do |key, label|
        old, new = c["fields"][key]
        { "label" => label, "old" => old.to_s, "new" => new.to_s } if c["fields"].key?(key)
      end
      members = c["positions"].map do |id, (old, new)|
        m = members_by_id[id]
        { "name" => m ? member_name(m) : id, "url" => m && member_url(id), "code" => m && "#{m["party"]}-#{seat(m)}",
          "old" => old || "Not listed", "new" => new || "Not listed",
          "sort" => [m ? 0 : 1, m.to_h["last_name"].to_s, m.to_h["first_name"].to_s, id] }
      end.sort_by { |r| r.delete("sort") }
      { "seen_on" => c["seen_on"], "fields" => fields, "members" => members }
    end
  end

  # The /corrections/ page's list of changes to the official record
  # (data/out/corrections.json), newest first: the date this site first saw
  # each, its vote (linked when the vote has a page) and what changed, in
  # general terms. Each vote page lists the old and new values.
  def self.record_corrections(entries, votes_by_id)
    (entries || []).each_with_index.map do |c, i|
      v = votes_by_id[c["vote_id"]]
      fields = c["fields"] || {}
      n = (c["positions"] || {}).size
      what = []
      what << "Result" if fields.key?("result")
      what << "Counts" if fields.keys.any? { |k| k.end_with?("_count") }
      what << "#{n} #{n == 1 ? "member's position" : "members' positions"}" if n.positive?
      what = what.join(", ").capitalize
      vote = v ? "#{CHAMBER_NAMES[v["chamber"]]} roll call #{v["roll_number"]}, #{Filters.ap_date(v["vote_date"])}" : c["vote_id"]
      { "seen_on" => c["seen_on"], "vote" => vote, "url" => v && v["url"] && "#{v["url"]}#corrections",
        "what" => what, "sort" => [c["seen_on"].to_s, i] }
    end.sort_by { |r| r.delete("sort") }.reverse
  end

  # The House Clerk's floor proceedings for a day ("2025-11-19"); nil for anything else,
  # so a vote file can't put another link on the page.
  def self.floor_proceedings_url(day)
    day.is_a?(String) && day.match?(/\A\d{4}-\d{2}-\d{2}\z/) ? "https://clerk.house.gov/floor/#{day.delete("-")}.xml" : nil
  end

  # A Senate amendment's page on Congress.gov, from a Senate vote's congress and amendment
  # number ("S.Amdt. 2963"); nil for anything else, so a vote file can't put another link
  # on the page.
  def self.senate_amendment_url(vote)
    congress = vote["congress"]
    number = vote["amendment_number"].to_s[/\AS\.Amdt\. (\d{1,5})\z/, 1]
    return nil unless vote["chamber"] == "senate" && congress.is_a?(Integer) && congress.positive? && number
    "https://www.congress.gov/amendment/#{Filters.ordinal(congress)}-congress/senate-amendment/#{number}"
  end

  # Who made the motion a House vote decided, or offered its amendment (yan.export.movers),
  # as on the vote's date: name, link, portrait initials and party-seat code, as the sponsor
  # line has them. Nil when the vote file names no one, or a member not in the data.
  def self.mover_view(entry, members_by_id, latest_by_id)
    id = entry.is_a?(Hash) && entry["bioguide_id"]
    m = id && (members_by_id[id] || latest_by_id[id]) or return nil
    { "name" => member_name(m), "url" => member_url(m["bioguide_id"]), "bioguide_id" => m["bioguide_id"],
      "initials" => initials(m), "code" => "#{m["party"]}-#{seat(m)}" }
  end

  # Everything the tally, by-party and against-majority blocks need for one vote.
  # members_by_id is as of the vote (members_as_of), except latest_by_id, the
  # fallback for the sponsor.
  def self.vote_view(vote, doc, members_by_id, latest_by_id = members_by_id)
    words = words(doc["positions"])
    counts = Hash.new(0)
    other = Hash.new(0)
    doc["positions"].each_value do |raw|
      kind = position_kind(raw)
      counts[kind] += 1
      other[raw] += 1 if kind == "other"
    end

    tally = []
    # Election of the Speaker: tallied by candidate, in descending order.
    other.sort_by { |name, n| [-n, name] }.each { |name, n| tally << { "label" => name, "count" => n } }
    tally << { "label" => words["yes"], "count" => counts["yes"], "mark" => "yea" } if other.empty? || counts["yes"].positive?
    tally << { "label" => words["no"], "count" => counts["no"], "mark" => "nay" } if other.empty? || counts["no"].positive?
    tally << { "label" => "Present", "count" => counts["present"], "mark" => "present" }
    tally << { "label" => "Not Voting", "count" => counts["not_voting"], "mark" => "nv" }

    total = doc["positions"].size
    pct = ->(n) { total.zero? ? 0 : (100.0 * n / total).round(1) }

    by_party = PARTIES.filter_map do |p|
      t = doc["party_totals"][p] or next
      { "party" => p, "name" => PARTY_NAMES[p], "yes" => t.fetch("yes", 0), "no" => t.fetch("no", 0),
        "present" => t.fetch("present", 0), "not_voting" => t.fetch("not_voting", 0),
        "other" => t.fetch("other", 0) }
    end

    against = doc["against_party_majority"].map do |a|
      m = members_by_id[a["bioguide_id"]] || {}
      caucus = m["caucus_party"]
      majority = doc["caucus_majority_position"][caucus]
      { "name" => member_name(m), "url" => member_url(a["bioguide_id"]),
        "bioguide_id" => a["bioguide_id"], "initials" => initials(m),
        "code" => "#{m["party"]}-#{seat(m)}", "position" => a["position"],
        "caucus" => caucus, "majority" => majority && words[majority],
        "sort" => [m["last_name"].to_s, m["first_name"].to_s] }
    end.sort_by { |a| a.delete("sort") }

    # Party and seat when the measure was introduced; the member's latest in data without those columns.
    introduced = vote["sponsor_party"] && %w[party chamber state district].to_h { |k| [k, vote["sponsor_#{k}"]] }
    sponsor = (m = latest_by_id[vote["sponsor_bioguide_id"]]) && {
      "name" => member_name(m), "url" => member_url(m["bioguide_id"]), "bioguide_id" => m["bioguide_id"],
      "initials" => initials(m),
      "code" => "#{(introduced || m)["party"]}-#{seat(introduced || m)}"
    }
    motion_by = mover_view(doc["motion_by"], members_by_id, latest_by_id)
    motion_by["source_url"] = floor_proceedings_url(doc.dig("motion_by", "day")) if motion_by
    # A Senate amendment's sponsor is from Congress.gov; a House one, from the Clerk's roll call.
    amendment_by = mover_view(doc["amendment_by"], members_by_id, latest_by_id)
    amendment_by["source_url"] = senate_amendment_url(vote) if amendment_by && vote["chamber"] == "senate"

    {
      "vote" => vote, "words" => words, "sponsor" => sponsor, "tally" => tally, "has_other" => !other.empty?,
      "motion_by" => motion_by, "amendment_by" => amendment_by,
      "total" => total, "yes_pct" => pct.call(counts["yes"]), "no_pct" => pct.call(counts["no"]),
      "by_party" => by_party, "party_grid" => other.empty? ? party_grid(by_party, words) : [],
      "state_map" => other.empty? ? state_map(vote["chamber"], doc["positions"], members_by_id, words) : nil,
      "against" => against, "share" => SHARE_WORDS[vote["required_share"]],
      "summary" => summary_view(doc["summary"]),
      "bill_path" => bill_path_view(doc["path"]),
      "schedule_name" => doc["floor_schedule_name"],
      "corrections" => corrections_view(doc, members_by_id, words)
    }
  end
end
