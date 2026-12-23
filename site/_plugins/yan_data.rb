# Loads the pipeline's JSON (data/out/) and generates a page per vote and per
# member. All counts and definitions come from the pipeline; this file only
# joins and arranges them for display.
#
#   site.data["meta"]      data/out/meta.json
#   site.data["votes"]     data/out/votes.json, newest first, each with a url
#   site.data["members"]   data/out/members.json, sorted by name, each with a url
#   site.data["leads"]     the newest vote overall and per chamber, prepared for display
#   site.data["vote_volume"]  roll calls per week by chamber and kind of vote (Yan.vote_volume)
#   site.data["policy_volume"]  roll calls by policy area, chamber and kind of vote (Yan.policy_volume)
#   site.data["party_majorities"]  each caucus's majority by chamber and kind of vote, for /votes/parties/
#                          (Yan.party_majorities); nil until the export carries each caucus's Yeas and Nays
#   site.data["trends"]    data/out/trends.json by chamber and month, for /trends/ (Yan.trends); nil until exported
#   site.data["policy_areas"]  each policy area's measures, for /policy-areas/ and a page per area (Yan.policy_areas)
#   site.data["policy_area_urls"]  each policy area's page, by area name
#   site.data["district_map"]  site/_maps/{congress}.json with each district's member (Yan.district_map)
#   site.data["zip_lookup"]  the URL of that map's ZIP code lookup, or nil when there's none
#   site.data["meetings"]  each chamber's last and next sitting, for the home page (Yan.meeting_lines)
#   site.data["home"]      the home page's modules: week, closest, against; leaders (shown on /members/)
#   site.data["record_corrections"]  data/out/corrections.json for /corrections/ (Yan.record_corrections)
#   site.data["committees"]  data/out/committees.json, each with a url and members by side (Yan.committees_view)
#   site.data["closed_meetings"]  data/out/closed_meetings.json: upcoming, recent and today's (Yan.closed_meetings)
#   site.data["hearings"]  data/out/hearings.json, with open_meetings.json's markups and business
#                          meetings: this week's, by day (Yan.hearings); each committee
#                          page's are in its committee's "hearings"
#   site.data["senate_actions"]  data/out/senate_floor_actions.json by day, with recent days (Yan.senate_actions)
#   site.data["voice_confirmations"]  data/out/senate_voice_confirmations.json: counts per day and in all
#                          (Yan.voice_confirmations)
#   site.data["laws"]      data/out/laws_and_vetoes.json by day, with the latest few (Yan.laws_and_vetoes)
#   site.data["awaiting_president"]  its measures presented to the President with no outcome yet
#                          (Yan.awaiting_president)
#   site.data["bill_funnel"]  data/out/bill_funnel.json for /bills/: the newest Congress's steps and a table
#                          per measure group (Yan.bill_funnel); nil until first exported
#   site.data["policy_area_introduced"]  data/out/policy_area_introduced.json's Congresses, for
#                          /policy-areas/: measures introduced and with a roll call, by area; [] until exported
#   site.data["court"]     data/out/supreme_court_arguments.json: upcoming and this term's argued, by day
#                          (Yan.court_arguments)
#
# Routes: /votes/{congress}/{chamber}/{session}/{roll}/ (roll numbers restart
# each session), /members/{bioguide_id}/, /committees/{committee_id}/,
# /policy-areas/{slug}/ and /bills/{congress}/{type}-{number}/ (each bill or
# resolution with a roll call).

require "date"
require "json"

module Yan
  PARTY_NAMES = { "D" => "Democrat", "I" => "Independent", "R" => "Republican" }.freeze
  PARTIES = PARTY_NAMES.keys.freeze # alphabetical: the one ordering rule
  CHAMBER_NAMES = { "house" => "House", "senate" => "Senate" }.freeze
  # The caucus an independent's profile names ("the Democratic caucus").
  CAUCUS_NAMES = { "D" => "Democratic", "R" => "Republican" }.freeze
  STATE_NAMES = {
    "AK" => "Alaska", "AL" => "Alabama", "AR" => "Arkansas", "AS" => "American Samoa", "AZ" => "Arizona",
    "CA" => "California", "CO" => "Colorado", "CT" => "Connecticut", "DC" => "District of Columbia",
    "DE" => "Delaware", "FL" => "Florida", "GA" => "Georgia", "GU" => "Guam", "HI" => "Hawaii", "IA" => "Iowa",
    "ID" => "Idaho", "IL" => "Illinois", "IN" => "Indiana", "KS" => "Kansas", "KY" => "Kentucky",
    "LA" => "Louisiana", "MA" => "Massachusetts", "MD" => "Maryland", "ME" => "Maine", "MI" => "Michigan",
    "MN" => "Minnesota", "MO" => "Missouri", "MP" => "Northern Mariana Islands", "MS" => "Mississippi",
    "MT" => "Montana", "NC" => "North Carolina", "ND" => "North Dakota", "NE" => "Nebraska",
    "NH" => "New Hampshire", "NJ" => "New Jersey", "NM" => "New Mexico", "NV" => "Nevada", "NY" => "New York",
    "OH" => "Ohio", "OK" => "Oklahoma", "OR" => "Oregon", "PA" => "Pennsylvania", "PR" => "Puerto Rico",
    "RI" => "Rhode Island", "SC" => "South Carolina", "SD" => "South Dakota", "TN" => "Tennessee",
    "TX" => "Texas", "UT" => "Utah", "VA" => "Virginia", "VI" => "U.S. Virgin Islands", "VT" => "Vermont",
    "WA" => "Washington", "WI" => "Wisconsin", "WV" => "West Virginia", "WY" => "Wyoming"
  }.freeze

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

  # The plain-language definition for a vote's question, from _data/procedures.yml.
  # Measure-type notes ("Bills become law if…") go with passage votes.
  def self.procedure(v, procedures)
    q = (procedures["questions"] || []).find do |p|
      Regexp.new(p["match"], Regexp::IGNORECASE).match?(v["question"].to_s) &&
        (p["title"].nil? || Regexp.new(p["title"], Regexp::IGNORECASE).match?(v["measure_title"].to_s))
    end
    return nil unless q

    note = (procedures["measures"] || []).find { |m| m["types"].include?(v["bill_type"]) }
    { "key" => q["key"], "term" => q["term"], "definition" => q["definition"], "more" => q["more"],
      "measure_note" => (%w[passage suspend].include?(q["key"]) && note) ? note["definition"] : nil }
  end

  # The dictionary page's entries: every question, kind of measure and other
  # floor term in procedures.yml, in A-Z order by term, each with its own
  # page's url (/how/dictionary/{key}/, DictionaryTermPage) and its `see`
  # keys resolved to [{ "key", "term", "url" }] (an unknown key raises, so a
  # typo stops the build rather than linking nowhere). Keys are lowercase
  # letters and underscores (yan_data_procedures_test), so each makes a plain path.
  def self.dictionary(procedures)
    entries = %w[questions measures terms].flat_map { |list| procedures[list] || [] }
    by_key = entries.to_h { |e| [e["key"], e] }
    url = ->(k) { "/how/dictionary/#{k}/" }
    entries.sort_by { |e| e["term"].downcase }.map do |e|
      see = (e["see"] || []).map { |k| { "key" => k, "term" => by_key.fetch(k)["term"], "url" => url.call(k) } }
      e.slice("key", "term", "definition", "more").merge("see" => see, "url" => url.call(e["key"]))
    end
  end

  # The House schedule's heading without its "Items that may be considered"
  # lead-in: "Under suspension of the rules", "Pursuant to a rule", or nil.
  def self.schedule_category(category)
    rest = category.to_s.sub(/\AItems that may be considered\s*/, "")
    rest.empty? ? nil : rest[0].upcase + rest[1..]
  end

  # "3 p.m.", "10:30 a.m.", "noon"
  def self.clock_label(t)
    return "noon" if t.hour == 12 && t.minute.zero?

    hour = t.hour % 12
    hour = 12 if hour.zero?
    "#{hour}#{t.minute.zero? ? "" : format(":%02d", t.minute)} #{t.hour < 12 ? "a.m." : "p.m."}"
  end

  # "2026-11-16T15:00:00" (Eastern) -> "Monday, Nov. 16, 2026, at 3 p.m. ET"
  def self.convene_label(iso)
    t = DateTime.strptime(iso, "%Y-%m-%dT%H:%M:%S")
    "#{Date::DAYNAMES[t.wday]}, #{Filters.ap_date(t)}, at #{clock_label(t)} ET"
  end

  # Each chamber's official live floor pages, for the home page's floor band.
  # The House's is the Clerk's YouTube stream: live.house.gov's player
  # doesn't play on phones.
  LIVE_FLOOR = {
    "senate" => { "watch_url" => "https://www.senate.gov/floor/", "watch_label" => "Floor webcast",
                  "floor_url" => "https://www.senate.gov/legislative/floor_activity_pail.htm",
                  "floor_label" => "Floor proceedings" },
    "house" => { "watch_url" => "https://www.youtube.com/USHouseClerk/live", "watch_label" => "Floor video",
                 "floor_url" => "https://clerk.house.gov/FloorSummary", "floor_label" => "Floor summary" }
  }.freeze

  # One line per chamber for the home page's floor band, from the export's
  # floor_status: when it convened if it hadn't adjourned as of the data,
  # else when it's next set to convene (left out when that's a pro forma
  # session). The page shows a line only from its time on (live-floor.js),
  # since the site is rebuilt hourly and the Senate's file changes only when
  # it adjourns. Times carry their Eastern offset, so the label reads in ET.
  # "in_session" only when the data shows the chamber convened, not when the
  # line comes from a scheduled time.
  def self.live_floor(status)
    return [] unless status

    %w[senate house].filter_map do |chamber|
      s = status[chamber] or next
      at, verb = if s["convened_at"]
                   [s["convened_at"], "Convened"]
                 elsif s["next_convene_at"] && s["next_convene_pro_forma"] != true
                   [s["next_convene_at"], "Scheduled to convene"]
                 end
      next unless at

      t = DateTime.iso8601(at)
      LIVE_FLOOR[chamber].merge("chamber" => chamber, "name" => CHAMBER_NAMES[chamber], "from" => t.iso8601,
                                "label" => "#{verb} at #{clock_label(t)} ET", "in_session" => verb == "Convened")
    rescue Date::Error
      next
    end
  end

  # The Senate's next convene time, or nil once it has passed (a failed
  # fetch can leave a stale one). `now` is the build time in ET; a Date reads
  # as its midnight. Both are ET wall-clock times, so their ISO strings
  # compare in time order.
  def self.upcoming_convene(iso, now)
    iso unless iso.nil? || iso < now.strftime("%Y-%m-%dT%H:%M:%S")
  end

  # One line per chamber for the home page: when it last met and when it's
  # next set to meet. "Last met" is its newest sitting in session_days.json
  # that has adjourned (a sitting still under way is the floor band's), by
  # its legislative day. "Next meets" is floor_status's next convening, left
  # out once that time has passed (a failed fetch can leave a stale one).
  # Pro forma sittings are shown and labeled. Dates are written out, never
  # "today": the page is rebuilt hourly but can be read later. `now` is the
  # build time; a Date reads as its midnight.
  def self.meeting_lines(days, status, now)
    now = now.to_time
    %w[senate house].filter_map do |chamber|
      last = (days&.dig(chamber) || []).select { |d| d["adjourned_at"] && d["date"] }
                                      .max_by { |d| [d["date"], d["convened_at"].to_s] }
      last_label = if last
                     date = Date.iso8601(last["date"])
                     "#{Date::DAYNAMES[date.wday]}, #{Filters.ap_date(date)}#{" (pro forma)" if last["pro_forma"] == true}"
                   end
      s = status&.dig(chamber) || {}
      next_at = s["next_convene_at"] && DateTime.iso8601(s["next_convene_at"])
      next_label = if next_at && next_at.to_time >= now
                     convene_label(next_at.strftime("%Y-%m-%dT%H:%M:%S")) +
                       (s["next_convene_pro_forma"] == true ? " (pro forma session)" : "")
                   end
      next unless last_label || next_label

      { "chamber" => chamber, "name" => CHAMBER_NAMES[chamber], "last" => last_label, "next" => next_label }
    rescue Date::Error
      next
    end
  end

  # The floor schedule for display. Each item links to its roll call once
  # there is one (else to Congress.gov, when it's a bill or resolution).
  # "Coming up" lists items not yet decided, and for the House only
  # the newest published week: by the time the next week's schedule is out,
  # the current week's floor business is mostly done. A convene time already
  # past `now` (the build time in ET) is left out.
  def self.schedule_view(schedule, votes_by_id, now)
    items = schedule["items"].map do |item|
      vote = item["vote_id"] && votes_by_id[item["vote_id"]]
      item.merge("chamber_name" => CHAMBER_NAMES[item["chamber"]],
                 "category_label" => schedule_category(item["category"]),
                 "vote_url" => vote && vote["url"],
                 "result_label" => vote && vote["result_label"],
                 "decided_label" => decided_label(item))
    end
    house, senate = items.partition { |i| i["chamber"] == "house" }
    # Week -> heading -> items, in the schedule's own order.
    house_weeks = house.group_by { |i| i["week_date"] }.map do |week, rows|
      groups = rows.group_by { |i| i["category"] }.map { |category, r| { "category" => category, "items" => r } }
      { "week_date" => week, "groups" => groups }
    end
    next_convene = upcoming_convene(schedule["senate_next_convene_et"], now)
    pro_forma = schedule.dig("floor_status", "senate", "next_convene_pro_forma") == true
    latest_week = house_weeks.last
    {
      "upcoming_senate" => senate.reject { |i| i["vote_id"] },
      "upcoming_house" => house.select { |i| i["week_date"] == latest_week["week_date"] && house_pending?(i) },
      "upcoming_week" => latest_week && latest_week["week_date"],
      "house_weeks" => house_weeks,
      "senate" => senate,
      "senate_next_convene" => next_convene && "#{convene_label(next_convene)}#{" (pro forma session)" if pro_forma}",
      "senate_next_convene_pro_forma" => pro_forma
    }
  end

  # A House item with neither a roll call nor a decision without one.
  def self.house_pending?(item)
    !item["vote_id"] && !item["decided_label"]
  end

  # The Clerk's question, how it was decided, and the date, for a House item
  # decided by voice vote or without objection; nil for any other.
  def self.decided_label(item)
    question, outcome, date = item.values_at("decided_question", "decided_outcome", "decided_date")
    return unless question && outcome && date

    "#{question}: #{outcome}, #{Filters.ap_date(Date.parse(date))}"
  end

  # The board's first screen: each chamber on the build date (`now`, in ET).
  # Its session line, the roll calls taken that day, and what it decided that
  # day without a roll call: for the House, the schedule items the Clerk shows
  # decided; for the Senate, the measures its floor log shows passed by
  # unanimous consent or voice vote (`senate_days`, Yan.senate_actions' days).
  # The heading names the date rather than saying "today": the site is rebuilt
  # only when the data changes, so the page can still be up the next day.
  # `live` is live_floor's result.
  def self.board_today(items, votes, live, now, senate_days = [])
    day = now.to_date
    chambers = %w[house senate].map do |chamber|
      decided = items.select do |i|
        i["chamber"] == chamber && !i["vote_id"] && i["decided_label"] && i["decided_date"] == day.to_s
      end
      # The Senate's measures passed without a roll call that day, from its floor log (Yan.senate_actions).
      senate_actions = chamber == "senate" ? (senate_days.find { |d| d["date"] == day.to_s } || {})["actions"] : nil
      { "chamber" => chamber, "name" => CHAMBER_NAMES[chamber],
        "session" => today_session(live.find { |l| l["chamber"] == chamber }, day),
        "roll_calls" => votes.count { |v| v["chamber"] == chamber && v["vote_date"] == day.to_s },
        "decided" => decided, "senate_actions" => senate_actions || [] }
    end
    { "date" => day.to_s, "label" => "#{Date::DAYNAMES[day.wday]}, #{Filters.ap_date(day)}", "chambers" => chambers }
  end

  # A chamber's session line for the day `day`, from its live_floor entry:
  # the entry's own label when its time falls on that day ("Convened at
  # 12 p.m. ET"), else the day it names; nil with no entry. "from" lets
  # live-floor.js flag it once its time has come, as on the home page.
  def self.today_session(line, day)
    return unless line

    t = DateTime.iso8601(line["from"])
    text = if t.to_date == day then line["label"]
           elsif t.to_date > day then "Next set to convene #{convene_label(t.strftime("%Y-%m-%dT%H:%M:%S"))}"
           else "Convened #{Filters.ap_date(t)}, at #{clock_label(t)} ET"
           end
    { "text" => text, "from" => line["from"], "in_session" => line["in_session"] }
  end

  # For each chamber whose newest roll call is from before the build date
  # (`now`, in ET), a line saying so, plus, for the House, the measures it
  # decided without a roll call on the latest day since then, from the floor
  # schedule. Dates are named, as the page may be read a day later. Chambers
  # with no roll calls on file, or one on the build date, have no line.
  def self.quiet_since(items, votes, now)
    today = now.to_date.to_s
    %w[house senate].each_with_object({}) do |chamber, out|
      last = votes.find { |v| v["chamber"] == chamber } or next
      next if last["vote_date"] >= today

      name = CHAMBER_NAMES[chamber]
      line = "No recorded #{name} votes since #{Filters.ap_date(last["vote_date"])}."
      decided = items.select do |i|
        i["chamber"] == chamber && !i["vote_id"] && i["decided_label"] && i["decided_date"].to_s > last["vote_date"]
      end
      if (day = decided.map { |i| i["decided_date"] }.max)
        n = decided.count { |i| i["decided_date"] == day }
        line += " On #{Filters.ap_date(day)}, the #{name} decided #{n} #{n == 1 ? "measure" : "measures"} on its floor schedule without a recorded vote."
      end
      out[chamber] = line
    end
  end

  SENATE_METHODS = { "unanimous_consent" => "Unanimous consent", "voice_vote" => "Voice vote" }.freeze
  # /activity/ shows the actions of the latest few days in the log, not those since the build
  # date: the site rebuilds only when data changes, so a date-relative list could go stale.
  SENATE_ACTIONS_RECENT_DAYS = 3

  # senate_floor_actions.json's actions (newest first), for /votes/senate-no-roll-call/ and
  # /activity/: grouped by day, each with its method's label and, when the measure has a roll
  # call on this site, that vote's page. "recent" is the latest SENATE_ACTIONS_RECENT_DAYS
  # days; "since", the earliest day logged.
  def self.senate_actions(actions, votes_by_id)
    lines = (actions || []).map do |a|
      vote = votes_by_id[a["vote_id"]]
      a.slice("action_date", "measure_label", "title", "kind", "method", "action_text", "congress_gov_url",
              "floor_log_url").merge(
        "method_label" => SENATE_METHODS.fetch(a["method"], a["method"]),
        "vote_url" => vote && vote["url"]
      )
    end
    days = lines.chunk_while { |a, b| a["action_date"] == b["action_date"] }.map do |day|
      { "date" => day.first["action_date"], "actions" => day }
    end
    { "days" => days, "recent" => days.first(SENATE_ACTIONS_RECENT_DAYS), "count" => lines.size,
      "since" => days.last && days.last["date"] }
  end

  # senate_voice_confirmations.json's days (newest first), for /votes/senate-no-roll-call/:
  # each day's counts, and the totals across them, each count also as "<key>_label" with
  # commas (23,779). "since" is the earliest day logged.
  VOICE_CONFIRMATION_COUNTS = %w[nominations nominees military_nominations military_nominees].freeze

  def self.voice_confirmations(days)
    with_labels = ->(counts) { counts.merge(counts.slice(*VOICE_CONFIRMATION_COUNTS).to_h { |k, v| ["#{k}_label", with_commas(v)] }) }
    days = (days || []).map do |d|
      with_labels.call(d.slice("date", "floor_log_url", *VOICE_CONFIRMATION_COUNTS))
    end
    totals = with_labels.call(VOICE_CONFIRMATION_COUNTS.to_h { |k| [k, days.sum { |d| d[k] }] })
    { "days" => days, "totals" => totals, "since" => days.last && days.last["date"] }
  end

  # /activity/ lists this many of the latest laws and vetoes; /votes/laws/ lists them all.
  LAWS_RECENT = 5

  # laws_and_vetoes.json's outcomes (newest first), for /votes/laws/ and /activity/: grouped
  # by day, each with what happened in Congress.gov's terms ("Became Public Law 119-45",
  # "Vetoed by the President") and, when the measure has a roll call on this site, that
  # vote's page. "recent" is the latest LAWS_RECENT; "laws" and "vetoes" count each kind.
  def self.laws_and_vetoes(outcomes, votes_by_id)
    lines = (outcomes || []).map do |o|
      vote = votes_by_id[o["vote_id"]]
      o.slice("outcome", "outcome_date", "measure_label", "title", "law_number", "over_veto").merge(
        "label" => outcome_label(o),
        "congress_gov_url" => web_url(o["congress_gov_url"]),
        "vote_url" => vote && vote["url"]
      )
    end
    days = lines.chunk_while { |a, b| a["outcome_date"] == b["outcome_date"] }.map do |day|
      { "date" => day.first["outcome_date"], "outcomes" => day }
    end
    { "days" => days, "recent" => lines.first(LAWS_RECENT), "count" => lines.size,
      "laws" => lines.count { |l| l["outcome"] == "became_law" },
      "vetoes" => lines.count { |l| l["outcome"] != "became_law" } }
  end

  # laws_and_vetoes.json's "awaiting" (soonest deadline first), for /votes/laws/: each
  # measure presented to the President with no outcome on Congress.gov yet, with its vote
  # page when it has a roll call here. "ended" is true once the build date (`now`, in ET)
  # is past the deadline, as Congress.gov can take days to record the outcome.
  def self.awaiting_president(awaiting, votes_by_id, now)
    today = now.to_date
    (awaiting || []).map do |a|
      vote = votes_by_id[a["vote_id"]]
      a.slice("measure_label", "title", "presented_date", "deadline_date").merge(
        "congress_gov_url" => web_url(a["congress_gov_url"]),
        "vote_url" => vote && vote["url"],
        "ended" => Date.parse(a["deadline_date"]) < today
      )
    end
  end

  # The steps of the bill funnel, in order, and the measure groups, each with the last
  # step it can reach (bill_funnel mart): only bills and joint resolutions go to the
  # President; a simple resolution goes through one chamber.
  FUNNEL_STEPS = [
    ["introduced", "Introduced"], ["past_committee", "Past committee"],
    ["passed_one_chamber", "Passed one chamber"], ["passed_both_chambers", "Passed both chambers"],
    ["became_law", "Became law"]
  ].freeze
  FUNNEL_GROUPS = [
    ["bills", "Bills and joint resolutions", 5],
    ["concurrent_resolutions", "Concurrent resolutions", 4],
    ["simple_resolutions", "Simple resolutions", 3]
  ].freeze

  # bill_funnel.json for /bills/: nil before the first download (no stages). "lead" is the
  # newest Congress's bills and joint resolutions, one bar per step, each with its share of
  # those introduced ("width" is that share, at least 0.5 when nonzero so a bar shows).
  # "groups" has a table per measure group: each Congress, newest first, with its counts at
  # the same point in its term as the newest Congress ("at_point") and, for a finished
  # Congress, in its whole term ("whole"; nil for the newest, whose counts are the same).
  def self.bill_funnel(doc)
    stages = (doc || {})["stages"] || []
    return nil if stages.empty?

    newest = doc["newest_congress"]
    by_key = stages.to_h { |s| [[s["congress"], s["measure_group"], s["stage"]], s] }
    congresses = stages.map { |s| s["congress"] }.uniq.sort.reverse
    groups = FUNNEL_GROUPS.map do |key, label, last|
      steps = FUNNEL_STEPS.first(last)
      rows = congresses.map do |c|
        found = steps.map { |step, _| by_key[[c, key, step]] }
        next if found.all?(&:nil?)

        at_point = found.map { |s| s ? s["measures_at_same_point"] : 0 }
        whole = found.map { |s| s ? s["measures"] : 0 }
        { "congress" => c, "is_newest" => c == newest,
          "same_point_date" => found.compact.first["same_point_date"],
          "at_point" => funnel_cells(at_point), "whole" => c == newest ? nil : funnel_cells(whole) }
      end.compact
      { "key" => key, "label" => label, "steps" => steps.map(&:last), "congresses" => rows }
    end
    lead_row = groups.first["congresses"].find { |r| r["is_newest"] }
    lead = lead_row && FUNNEL_STEPS.each_with_index.map do |(_, label), i|
      cell = lead_row["at_point"][i]
      share = cell["share"] || 100.0
      { "label" => label, "count" => cell["count_label"], "share" => cell["share_label"],
        "width" => cell["count"].positive? ? [share, 0.5].max.round(2) : 0 }
    end
    { "newest_congress" => newest, "as_of_date" => doc["as_of_date"], "days_into_term" => doc["days_into_term"],
      "lead" => lead, "groups" => groups }
  end

  # Counts for one Congress and group, each after the first with its share of those
  # introduced (one decimal; nil when none were introduced).
  def self.funnel_cells(counts)
    introduced = counts.first
    counts.each_with_index.map do |n, i|
      share = i.positive? && introduced.positive? ? n * 100.0 / introduced : nil
      { "count" => n, "count_label" => with_commas(n), "share" => share,
        "share_label" => share && format("%.1f%%", share) }
    end
  end

  # 12345 -> "12,345"
  def self.with_commas(n)
    n.to_s.reverse.scan(/\d{1,3}/).join(",").reverse
  end

  def self.outcome_label(outcome)
    case outcome["outcome"]
    when "became_law"
      law = outcome["law_number"] ? "Became #{outcome["law_type"] == "private" ? "Private" : "Public"} Law #{outcome["law_number"]}" : "Became law"
      outcome["over_veto"] ? "#{law} over the President's veto" : law
    when "vetoed" then "Vetoed by the President"
    when "pocket_vetoed" then "Pocket vetoed"
    else outcome["outcome"].to_s
    end
  end

  CLOSED_DAYS_BACK = 7

  # closed_meetings.json's meetings (earliest first), for /schedule/ and
  # /board/: "upcoming" from the build date (`now`, in ET) on,
  # "recent" from the CLOSED_DAYS_BACK days before it (latest first), and
  # "today" by chamber, less canceled meetings. Each line keeps the meeting
  # type, title and room as recorded (a blank one as nil); "status" is set only
  # when the meeting isn't as scheduled ("Canceled", "Postponed"). A committee links to its page on this site
  # (a subcommittee to its section there) when there is one.
  def self.closed_meetings(meetings, committees_by_id, now)
    today = now.to_date
    lines = (meetings || []).map { |m| meeting_line(m, committees_by_id) }
    # A canceled meeting isn't happening that day, so only /schedule/ lists it.
    by_chamber = %w[house senate].to_h do |chamber|
      [chamber, lines.select { |l| l["chamber"] == chamber && l["date"] == today.to_s && !l["canceled"] }]
    end
    { "upcoming" => lines.select { |l| l["date"] >= today.to_s },
      "recent" => lines.select { |l| l["date"] < today.to_s && l["date"] >= (today - CLOSED_DAYS_BACK).to_s }.reverse,
      "today" => by_chamber }
  end

  # One committee meeting from closed_meetings.json or hearings.json, for a line in a list.
  def self.meeting_line(m, committees_by_id)
    t = DateTime.strptime(m["meeting_time_et"], "%Y-%m-%dT%H:%M:%S")
    status = text_or_nil(m["meeting_status"])
    committees = (m["committees"] || []).filter_map do |c|
      closed_meeting_committee(c, committees_by_id) if text_or_nil(c["name"])
    end
    { "meeting_id" => m["meeting_id"], "chamber" => m["chamber"], "chamber_name" => CHAMBER_NAMES[m["chamber"]],
      "date" => t.to_date.to_s, "time" => "#{clock_label(t)} ET",
      "day" => "#{Date::DAYNAMES[t.wday]}, #{Filters.ap_date(t)}",
      "type" => text_or_nil(m["meeting_type"]), "title" => text_or_nil(m["title"]),
      "place" => text_or_nil([m["building"], m["room"]].filter_map { |s| text_or_nil(s) }.join(", ")),
      "status" => (status.nil? || status == "scheduled" ? nil : status.capitalize),
      "canceled" => status == "canceled",
      "url" => web_url(m["url"]),
      "committees" => committees }
  end

  HEARINGS_DAYS_AHEAD = 6
  COMMITTEE_HEARINGS_EARLIER = 20

  # hearings.json's hearings (earliest first). "week": today (the build date,
  # `now`, in ET) and the HEARINGS_DAYS_AHEAD days after, by day, canceled ones
  # included and labeled. "by_committee": each full committee's ID (a
  # subcommittee's hearing counts for its committee) to its "upcoming" hearings
  # (earliest first) and "earlier" ones (latest first, at most
  # COMMITTEE_HEARINGS_EARLIER of "earlier_total"). Each line is meeting_line's
  # plus its witnesses as listed: name, and position and organization joined as
  # "detail" (nil when neither is listed), and "video_url", the hearing's video
  # (nil until one is posted). A joint hearing of two committees
  # can be listed once per committee, under two event IDs: listings with the
  # same chamber, start, status, building, room and title (not blank) are one line, with every
  # committee (and every witness, once) and the first video listed.
  #
  # open_meetings: open_meetings.json's markups and business meetings, listed
  # with the hearings in time order (a hearing first at the same start). Each
  # line's "hearing" says which it is, and "kind" labels it: "Hearing", or the
  # meeting's type as listed without "Open", e.g. "Markup", "Meeting" or
  # "Business meeting" (nil when it has no type). A hearing and a meeting are
  # never merged.
  def self.hearings(hearings, committees_by_id, now, open_meetings = nil)
    today = now.to_date.to_s
    last = (now.to_date + HEARINGS_DAYS_AHEAD).to_s
    listed = (hearings || []).map { |h| [h, true] } + (open_meetings || []).map { |m| [m, false] }
    listed = listed.each_with_index.sort_by { |(m, hearing), i| [m["meeting_time_et"].to_s, hearing ? 0 : 1, i] }
                   .map do |(m, hearing), _|
      m.merge("hearing" => hearing, "kind" => hearing ? "Hearing" : meeting_kind(m["meeting_type"]))
    end
    # Untitled listings are never merged: the title is what makes two listings one hearing.
    joint = listed.each_with_index.group_by do |h, i|
      next [:untitled, i] unless text_or_nil(h["title"])

      [h["hearing"], h["chamber"], h["meeting_time_et"],
       *%w[meeting_status building room title].map { |k| text_or_nil(h[k]) }]
    end.transform_values { |pairs| pairs.map(&:first) }
    merged = joint.values.map do |same|
      same.first.merge("committees" => same.flat_map { |h| h["committees"] || [] }.uniq,
                       "witnesses" => same.flat_map { |h| h["witnesses"] || [] }.uniq,
                       "video_url" => same.filter_map { |h| web_url(h["video_url"]) }.first)
    end
    lines = merged.map do |h|
      witnesses = (h["witnesses"] || []).filter_map do |w|
        name = text_or_nil(w["name"])
        next unless name

        detail = [w["position"], w["organization"]].filter_map { |s| text_or_nil(s) }.join(", ")
        { "name" => name, "detail" => text_or_nil(detail) }
      end
      ids = (h["committees"] || []).filter_map { |c| c["committee_id"].to_s[0, 4] if c["committee_id"].is_a?(String) }
      meeting_line(h, committees_by_id).merge("witnesses" => witnesses, "committee_ids" => ids.uniq,
                                              "video_url" => web_url(h["video_url"]),
                                              "hearing" => h["hearing"], "kind" => h["kind"])
    end
    week = lines.select { |l| l["date"] >= today && l["date"] <= last }
                .chunk_while { |a, b| a["date"] == b["date"] }
                .map { |day| { "day" => day.first["day"], "hearings" => day } }
    by_committee = lines.flat_map { |l| l["committee_ids"].map { |id| [id, l] } }
                        .group_by(&:first).transform_values do |pairs|
      held = pairs.map(&:last)
      earlier = held.select { |l| l["date"] < today }.reverse
      { "upcoming" => held.select { |l| l["date"] >= today },
        "earlier" => earlier.first(COMMITTEE_HEARINGS_EARLIER), "earlier_total" => earlier.size }
    end
    { "week" => week, "by_committee" => by_committee }
  end

  # A committee meeting's type as a label: "Open Business Meeting" is "Business
  # meeting", "Markup" stays "Markup". nil when there's no type.
  def self.meeting_kind(type)
    label = text_or_nil(type.is_a?(String) ? type.sub(/\A\s*open\s+/i, "") : nil)
    label && label[0].upcase + label[1..].downcase
  end

  # supreme_court_arguments.json's cases (earliest first), for /supreme-court/.
  # "upcoming": those not yet argued, dated today (the build date, `now`, in ET)
  # or later, by day, earliest first. "argued": this October Term's (the build
  # date's term, October to September) that the Court records as argued, so a
  # case argued this morning moves there once it does, by day, latest day first.
  # A past date with no argument recorded (data not caught up, or postponed) is
  # in neither list.
  # Each line keeps the
  # Court's links (web URLs only) and "argued_with", the docket numbers of the
  # cases heard with it. A case with no name or date is left out.
  def self.court_arguments(arguments, now)
    today = now.to_date
    term = today.month >= 10 ? today.year : today.year - 1
    lines = (arguments || []).filter_map do |a|
      name = text_or_nil(a["case_name"])
      date = begin
        Date.iso8601(a["argument_date"].to_s)
      rescue Date::Error
        nil
      end
      next unless name && date

      { "docket" => a["docket"].to_s, "name" => name, "date" => date.to_s,
        "day" => "#{Date::DAYNAMES[date.wday]}, #{Filters.ap_date(date)}",
        "term" => date.month >= 10 ? date.year : date.year - 1,
        "argued" => a["is_argued"] == true, "lower_court" => text_or_nil(a["lower_court"]),
        "docket_url" => web_url(a["docket_url"]), "question_url" => web_url(a["question_presented_url"]),
        "transcript_url" => web_url(a["transcript_url"]), "audio_url" => web_url(a["audio_url"]),
        "argued_with" => Array(a["argued_with"]).grep(String) }
    end
    by_day = lambda do |ls|
      ls.chunk_while { |x, y| x["date"] == y["date"] }
        .map { |d| { "date" => d.first["date"], "day" => d.first["day"], "cases" => d } }
    end
    upcoming = lines.select { |l| l["date"] >= today.to_s && !l["argued"] }
    argued = lines.select { |l| l["argued"] && l["term"] == term }
    { "term" => term, "upcoming" => by_day.call(upcoming), "argued" => by_day.call(argued).reverse,
      "argued_count" => argued.size }
  end

  BOARD_HEARINGS_SHOWN = 4

  # The status board's hearings screen, from hearings' "week" (today and the
  # days ahead): per chamber (House, then Senate), its first
  # BOARD_HEARINGS_SHOWN hearings by day and "more", the count left out, so the
  # screen fits a wall display. Canceled ones are left out: the board has no
  # room for a hearing that won't happen, and so are markups and business
  # meetings (the screen lists hearings). nil when neither chamber has one.
  def self.board_hearings(week)
    lines = week.flat_map { |d| d["hearings"] }.reject { |l| l["canceled"] || !l["hearing"] }
    return nil if lines.empty?

    chambers = %w[house senate].map do |chamber|
      held = lines.select { |l| l["chamber"] == chamber }
      shown = held.first(BOARD_HEARINGS_SHOWN)
      days = shown.chunk_while { |a, b| a["date"] == b["date"] }
                  .map { |day| { "day" => day.first["day"], "hearings" => day } }
      { "chamber" => chamber, "name" => CHAMBER_NAMES[chamber], "days" => days, "more" => held.size - shown.size }
    end
    { "chambers" => chambers }
  end

  BOARD_COURT_DAYS = 4

  # The status board's Supreme Court screen, from court_arguments' view: the
  # cases dated today (the build date, `now`, in ET) and the
  # HEARINGS_DAYS_AHEAD days after, by day, earliest first. Today's include
  # those already argued, so a case stays on the screen the day it's heard.
  # The first BOARD_COURT_DAYS days, so the screen fits a wall display, and
  # "more", the count of days left out. nil when no case is dated in the window.
  def self.board_court(court, now)
    today = now.to_date.to_s
    last = (now.to_date + HEARINGS_DAYS_AHEAD).to_s
    argued_today = court["argued"].select { |d| d["date"] == today }.flat_map { |d| d["cases"] }
    upcoming = court["upcoming"].flat_map { |d| d["cases"] }.select { |c| c["date"] <= last }
    # Argued first within today, each list in its own order.
    days = (argued_today + upcoming).each_with_index.sort_by { |c, i| [c["date"], i] }.map(&:first)
                                    .chunk_while { |a, b| a["date"] == b["date"] }
                                    .map { |d| { "date" => d.first["date"], "day" => d.first["day"], "cases" => d } }
    return nil if days.empty?

    { "days" => days.first(BOARD_COURT_DAYS), "more" => [days.size - BOARD_COURT_DAYS, 0].max }
  end

  def self.closed_meeting_committee(c, committees_by_id)
    id = c["committee_id"].to_s
    page = committees_by_id[id[0, 4]]
    url = if page.nil? then nil
          elsif id.length == 4 then page["url"]
          else (page["subcommittees"] || []).find { |s| s["committee_id"] == id }&.fetch("url")
          end
    # A subcommittee's name ("Aviation") doesn't say whose it is: "parent" names its committee.
    parent = page["name"] if page && id.length > 4
    { "name" => c["name"].strip, "url" => url, "parent" => parent }
  end

  # A string with something in it, stripped; nil for nil, blank or a non-string.
  def self.text_or_nil(s)
    s.strip if s.is_a?(String) && !s.strip.empty?
  end

  CALENDAR_WEEKS_BACK = 2

  # The floor schedule as weeks of days, for /schedule/. The sources give no
  # day for an upcoming vote (the House lists measures by week; a Senate
  # cloture vote follows its motion by rule, not on a set date), so a day
  # holds only what is dated: the roll calls taken that day, and the time
  # the Senate is next due to convene. Items still to come are listed under
  # their week until its Friday has passed. Weeks run from CALENDAR_WEEKS_BACK
  # weeks before today's through the latest week anything is scheduled for;
  # Saturdays and Sundays appear only when a vote was taken or the Senate
  # convenes on them.
  # `view` is schedule_view's result; `votes` need url and result_label.
  # `now` is the build time in ET (a Date reads as its midnight).
  def self.schedule_calendar(view, votes, now, next_convene_iso)
    today = now.to_date
    monday = ->(d) { d - ((d.wday - 1) % 7) }
    this_week = monday.call(today)
    next_convene_iso = upcoming_convene(next_convene_iso, now)
    convene = next_convene_iso && DateTime.strptime(next_convene_iso, "%Y-%m-%dT%H:%M:%S")
    house_weeks = (view["house_weeks"] || []).select { |w| w["week_date"] }
    listed_weeks = [convene && monday.call(convene.to_date),
                    *house_weeks.map { |w| Date.parse(w["week_date"]) }].compact
    last_week = [this_week, *listed_weeks].max
    first_week = this_week - (7 * CALENDAR_WEEKS_BACK)
    span = (first_week.to_s..(last_week + 6).to_s)
    taken = votes.select { |v| span.cover?(v["vote_date"]) }
                 .sort_by { |v| [v["congress"], v["session"], v["roll_number"]] }
                 .group_by { |v| [v["vote_date"], v["chamber"]] }
    # On a weekend, open on the coming week if anything is listed for it,
    # unless the Senate still convenes this weekend: its time and pending
    # cloture motions are on this week.
    weekend = today.saturday? || today.sunday?
    convenes_this_week = convene && monday.call(convene.to_date) == this_week
    default = weekend && !convenes_this_week && listed_weeks.include?(this_week + 7) ? this_week + 7 : this_week
    # Pending cloture motions go in the week the Senate next convenes.
    senate_week = convene ? monday.call(convene.to_date) : default

    pro_forma = " (pro forma session)" if view["senate_next_convene_pro_forma"]

    weeks = (first_week..last_week).step(7).map do |mon|
      days = (mon..(mon + 6)).select do |d|
        d.wday.between?(1, 5) || taken.key?([d.to_s, "house"]) || taken.key?([d.to_s, "senate"]) ||
          d == convene&.to_date
      end
      days = days.map do |d|
        roll_calls = ->(chamber) do
          (taken[[d.to_s, chamber]] || []).map do |v|
            { "url" => v["url"], "label" => v["measure_label"] || v["question"], "result_label" => v["result_label"] }
          end
        end
        { "date" => d.to_s, "weekday" => Date::ABBR_DAYNAMES[d.wday],
          "label" => "#{Filters::AP_MONTHS[d.month - 1]} #{d.day}",
          "when" => if d < today then "past" elsif d == today then "today" else "future" end,
          "senate" => roll_calls.call("senate"), "house" => roll_calls.call("house"),
          "convene" => d == convene&.to_date ? "#{clock_label(convene)} ET#{pro_forma}" : nil }
      end
      house_week = house_weeks.find { |w| w["week_date"] == mon.to_s }
      # A House item listed but never put to a roll call (decided without one,
      # or it didn't come up) drops off once its week's Friday has passed.
      groups = house_week && mon + 4 >= today ? house_week["groups"] : []
      house_pending = groups.map { |g| g.merge("items" => g["items"].select { |i| house_pending?(i) }) }
                            .reject { |g| g["items"].empty? }
      house_decided = groups.flat_map { |g| g["items"].select { |i| i["decided_label"] && !i["vote_id"] } }
      { "week_date" => mon.to_s, "label" => "Week of #{Filters.ap_date(mon)}",
        "tab" => { this_week => "This week", this_week + 7 => "Next week" }
                   .fetch(mon, "#{Filters::AP_MONTHS[mon.month - 1]} #{mon.day}"),
        "days" => days, "roll_calls" => days.sum { |d| d["senate"].size + d["house"].size },
        "senate_pending" => mon == senate_week ? view["upcoming_senate"] || [] : [],
        "house_pending" => house_pending, "house_decided" => house_decided }
    end
    { "weeks" => weeks, "default_week" => default.to_s }
  end

  # Stops the build on a field that isn't a positive integer or a known
  # chamber, rather than writing it into the page's path.
  def self.vote_url(v)
    ok = %w[congress session roll_number].all? { |k| v[k].is_a?(Integer) && v[k].positive? }
    raise ArgumentError, "vote #{v["vote_id"].inspect}: bad URL fields" unless ok && CHAMBER_NAMES.key?(v["chamber"])

    "/votes/#{v["congress"]}/#{v["chamber"]}/#{v["session"]}/#{v["roll_number"]}/"
  end

  def self.member_url(id)
    "/members/#{id}/"
  end

  COMMITTEE_CHAMBERS = { "house" => "House", "senate" => "Senate", "joint" => "Joint" }.freeze

  # Stops the build on a committee ID outside staging's pattern ([HSJ] and three
  # letters; a subcommittee adds two digits to its committee's), rather than
  # writing it into a page path or anchor.
  def self.committee_url(id)
    raise ArgumentError, "committee #{id.inspect}: bad ID" unless id.is_a?(String) && id.match?(/\A[HSJ][A-Z]{3}\z/)

    "/committees/#{id}/"
  end

  def self.subcommittee_anchor(id, parent_id)
    raise ArgumentError, "subcommittee #{id.inspect}: bad ID" unless id.is_a?(String) && id.match?(/\A#{parent_id}\d{2}\z/)

    id
  end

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

  # The /find/ district map: shapes from site/_maps/{congress}.json
  # (scripts/build_district_map.py), each paired with the district's current
  # representative. "people" holds what the map's card shows for each seat,
  # with the state's senators. Nil when there's no map for this Congress.
  def self.district_map(map, members)
    return nil unless map

    card = ->(m) { { "name" => m["name"], "id" => m["bioguide_id"], "party" => m["party"] } }
    current = members.select { |m| m["is_current"] && m["is_voting_member"] }
    reps = current.select { |m| m["chamber"] == "house" }.to_h { |m| [[m["state"], m["district"].to_i], m] }
    senators = current.select { |m| m["chamber"] == "senate" }.group_by { |m| m["state"] }

    people = {}
    districts = map["districts"].map do |d|
      seat = { "chamber" => "house", "state" => d["state"], "district" => d["district"] }
      key = seat(seat)
      rep = reps[[d["state"], d["district"]]]
      people[key] = { "where" => where(seat), "rep" => rep && card.call(rep),
                      "senators" => (senators[d["state"]] || []).map(&card),
                      "places" => d["places"] || [], "more_places" => d["more_places"].to_i }
      { "seat" => key, "d" => d["d"], "where" => people[key]["where"],
        "rep_name" => rep && rep["name"], "rep_party" => rep && rep["party"],
        "url" => rep ? rep["url"] : "/members/?state=#{d["state"]}" }
    end
    { "width" => map["width"], "height" => map["height"], "borders" => map["borders"],
      "cities" => map["cities"] || [], "districts" => districts,
      # Every "<" escaped, so nothing in a name can end or confuse the script tag.
      "people_json" => JSON.generate(people).gsub("<", "\\u003c") }
  end

  # Each ring of an SVG path written as "Mx yl dx dy dx dy ...z" (the map scripts'
  # only form), as absolute [x, y] points.
  def self.path_rings(d)
    d.to_s.split("M").reject(&:empty?).map do |ring|
      nums = ring.tr("lz", "  ").split.map(&:to_f)
      x = nums[0]
      y = nums[1]
      [[x, y]] + nums[2..].each_slice(2).map { |dx, dy| [x += dx, y += dy] }
    end
  end

  # [min_x, min_y, max_x, max_y] around rings' points.
  def self.rings_box(rings)
    pts = rings.flatten(1)
    xs = pts.map(&:first)
    ys = pts.map(&:last)
    [xs.min, ys.min, xs.max, ys.max]
  end

  def self.boxes_meet?(a, b)
    a[0] <= b[2] && b[0] <= a[2] && a[1] <= b[3] && b[1] <= a[3]
  end

  # Inside a shape of rings (even-odd, so holes count as outside). The maps'
  # rings end short of their first point ("z" closes them), so each ring's
  # closing edge is added here.
  def self.point_in_rings?(x, y, rings)
    rings.count do |ring|
      (ring + [ring.first]).each_cons(2).count do |(x1, y1), (x2, y2)|
        (y1 > y) != (y2 > y) && x < x1 + (y - y1) * (x2 - x1) / (y2 - y1)
      end.odd?
    end.odd?
  end

  MEMBER_MAP_PAD = 0.12  # space around the district or state, as a share of its larger side
  MEMBER_MAP_MIN = 300   # smallest view width, in map units, so a small district shows its surroundings
  MEMBER_MAP_WIDTH = 640.0 # the map's widest drawn size in px; sets label size without JS (member-map.js)
  MEMBER_MAP_LABEL = [70, 16] # px a city's dot must be from a kept one's (x, y), or its label is left out
  MEMBER_MAP_CHAR = 7 # rough px per label character, to leave out a label that would run off the map
  INSETS = %w[AK HI].freeze # drawn apart from the other states, so neither is anyone's neighbor

  # The /find/ map's districts (site/_maps) read once for member pages: each
  # district's rings, box and seat, and each city with the seat it's in.
  # Nil without the map.
  def self.member_map_index(map)
    return nil unless map

    districts = map["districts"].map do |d|
      rings = path_rings(d["d"])
      seat = { "chamber" => "house", "state" => d["state"], "district" => d["district"] }
      d.merge("rings" => rings, "box" => rings_box(rings), "seat" => seat(seat), "where" => where(seat))
    end
    cities = (map["cities"] || []).map do |c|
      home = districts.find do |d|
        boxes_meet?(d["box"], [c["x"], c["y"], c["x"], c["y"]]) && point_in_rings?(c["x"], c["y"], d["rings"])
      end
      c.merge("state" => home && home["state"], "seat" => home && home["seat"])
    end
    { "districts" => districts, "cities" => cities }
  end

  # A current member's map on their page: a view around the representative's
  # district or the senator's state, every district in it (the member's own
  # "on", the rest of their state "own", other states' faint), and labels for
  # their state's cities in view, the largest first, leaving out any that would
  # crowd a kept one (those in the member's district or state flagged "in").
  # For a House member, the district's largest places too. Nil for former
  # members and for seats the map doesn't cover (delegates).
  def self.member_map(m, index)
    return nil unless index && m["is_current"] && m["is_voting_member"]

    house = m["chamber"] == "house"
    mine = index["districts"].select { |d| d["state"] == m["state"] && (!house || d["district"].to_i == m["district"].to_i) }
    return nil if mine.empty?

    x0, y0, x1, y1 = mine.map { |d| d["box"] }.transpose.each_with_index.map { |vs, i| i < 2 ? vs.min : vs.max }
    pad = [x1 - x0, y1 - y0].max * MEMBER_MAP_PAD
    # A small district's view grows around its center to the smallest size.
    w = [x1 - x0 + 2 * pad, MEMBER_MAP_MIN].max
    h = [y1 - y0 + 2 * pad, MEMBER_MAP_MIN * 0.6].max
    vx = (x0 + x1 - w) / 2
    vy = (y0 + y1 - h) / 2
    view = [vx, vy, vx + w, vy + h]
    u = w / MEMBER_MAP_WIDTH

    inset = INSETS.include?(m["state"])
    shown = index["districts"].select do |d|
      boxes_meet?(d["box"], view) && (d["state"] == m["state"] || (!inset && !INSETS.include?(d["state"])))
    end
    seats = mine.map { |d| d["seat"] }
    kept = []
    index["cities"].each_with_index.sort_by { |c, i| [c["tier"].to_i, i] }.each do |c, _|
      reach = (8 + c["name"].to_s.length * MEMBER_MAP_CHAR) * u
      label = c["side"] == "left" ? [c["x"] - reach, c["y"], c["x"], c["y"]] : [c["x"], c["y"], c["x"] + reach, c["y"]]
      next unless c["state"] == m["state"] && label[0] >= view[0] && label[2] <= view[2] &&
                  c["y"] - 6 * u >= view[1] && c["y"] + 12 * u <= view[3]
      next if kept.any? { |k| (k["x"] - c["x"]).abs < MEMBER_MAP_LABEL[0] * u && (k["y"] - c["y"]).abs < MEMBER_MAP_LABEL[1] * u }

      kept << c
    end
    district = mine.first if house
    {
      "view_box" => [vx, vy, w, h].map { |v| v.round(1) }.join(" "),
      "u" => u.round(3),
      "districts" => shown.map do |d|
        { "d" => d["d"], "where" => d["where"],
          "class" => seats.include?(d["seat"]) ? "on" : (d["state"] == m["state"] ? "own" : "other") }
      end,
      "cities" => kept.map { |c| c.slice("name", "x", "y", "side").merge("in" => seats.include?(c["seat"])) },
      "places" => district ? district["places"] || [] : [],
      "more_places" => district ? district["more_places"].to_i : 0,
    }
  end

  # Official social media accounts, in one fixed order for every member.
  # "icon" names the mark in _includes/account_icon.html.
  ACCOUNTS = [["x_url", "X", "x"], ["facebook_url", "Facebook", "facebook"], ["instagram_url", "Instagram", "instagram"],
              ["youtube_url", "YouTube", "youtube"], ["mastodon_url", "Mastodon", "mastodon"],
              ["bluesky_url", "Bluesky", "bluesky"]].freeze

  def self.accounts(m)
    ACCOUNTS.filter_map { |key, label, icon| m[key] && { "label" => label, "url" => m[key], "icon" => icon } }
  end

  # A link from the data, kept only as a web address: escaping keeps it inside
  # its href, but a "javascript:" or other scheme would still run when clicked.
  def self.web_url(url)
    url if url.is_a?(String) && url.match?(%r{\Ahttps?://}i)
  end

  # A Congress.gov bill page's text tab: "/text" ends the path, ahead of any
  # query or fragment ("…/house-bill/1?s=1" -> "…/house-bill/1/text?s=1").
  def self.text_url(url)
    url && url.sub(%r{/?(?=[?#]|\z)}, "/text")
  end

  # Member fields that hold links, website first (website_label reads it).
  MEMBER_LINKS = ["website_url", "contact_form_url", *ACCOUNTS.map(&:first)].freeze

  # "https://www.example.house.gov/" -> "example.house.gov"
  def self.website_label(url)
    url && url.sub(%r{\Ahttps?://(www\.)?}, "").chomp("/")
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

  TERRITORIES = %w[AS DC GU MP PR VI].freeze

  # The vote page map and by-state table for one vote. "seats" is what the map draws
  # (site/assets/js/vote-map.js): for each House seat ("KY-4", "WY") or Senate
  # state ("KY"), its members' marks in last-name order and a hover title. DC
  # and the territories aren't on the map (their delegates can't vote on the
  # House floor) but are in the table; "unmapped" counts them, with members of
  # no known state, for a note. Members are as of the vote (members_as_of).
  def self.state_map(chamber, positions, members_by_id, words)
    return nil if positions.empty?

    labels = { "yes" => words["yes"], "no" => words["no"], "present" => "Present", "not_voting" => "Not Voting" }
    house = chamber == "house"
    counts = Hash.new { |h, k| h[k] = Hash.new(0) }
    seats = {}
    unmapped = 0
    positions.sort_by { |id, _| [members_by_id.dig(id, "last_name").to_s, id] }.each do |id, raw|
      m = members_by_id[id] || {}
      kind = position_kind(raw)
      counts[m["state"]][kind] += 1 if STATE_NAMES.key?(m["state"])
      if !STATE_NAMES.key?(m["state"]) || TERRITORIES.include?(m["state"]) || (house && m["chamber"] != "house")
        unmapped += 1
        next
      end
      s = seats[house ? seat(m) : m["state"]] ||= { "where" => house ? where(m) : STATE_NAMES[m["state"]], "marks" => [], "who" => [] }
      s["marks"] << MARKS[kind]
      s["who"] << "#{member_name(m)} (#{m["party"]}), #{labels[kind]}"
    end
    seats = seats.transform_values { |s| { "marks" => s["marks"], "title" => "#{s["where"]}: #{s["who"].join("; ")}" } }
    {
      "chamber" => chamber, "unmapped" => unmapped,
      # Every "<" escaped, so nothing in a name can end or confuse the script tag.
      "seats_json" => JSON.generate(seats).gsub("<", "\\u003c"),
      # The text version: one row per state, by name.
      "table" => counts.sort_by { |state, _| STATE_NAMES[state] }.map do |state, c|
        { "name" => STATE_NAMES[state], "yes" => c["yes"], "no" => c["no"], "present" => c["present"], "not_voting" => c["not_voting"] }
      end
    }
  end

  # Kinds of vote on the /activity/ charts, bottom of each stack first.
  # Questions group by their procedures.yml key; a key not listed here, or a
  # question with no definition, counts as procedural and other.
  VOTE_KINDS = [
    { "key" => "passage", "label" => "Passage",
      "procedures" => %w[passage suspend concur concur_amendment veto_override expel censure] },
    { "key" => "amendment", "label" => "Amendments", "procedures" => %w[amendment] },
    { "key" => "nomination", "label" => "Nominations", "procedures" => %w[nomination] },
    { "key" => "procedural", "label" => "Procedural and other", "procedures" => [] }
  ].freeze

  def self.vote_kind(procedure_key)
    (VOTE_KINDS.find { |k| k["procedures"].include?(procedure_key) } || VOTE_KINDS.last)["key"]
  end

  VOLUME_SLOT = 8 # chart units per week: a 6-unit bar and a 2-unit gap
  VOLUME_HEIGHT = 200 # px; the chart stretches to the page width, not its height

  # Roll calls per week (Monday to Sunday), by chamber and kind of vote, for
  # /activity/. Both chambers share the same weeks and scale, so
  # their bars compare. Weeks with no roll calls are kept, as gaps. Each week
  # carries its stacked segments (y from the top, in chart units) and a
  # one-line summary for the hover caption and the table.
  # A bar's counts by kind for the hover box (activity.js): "passage:4,procedural:5",
  # in VOTE_KINDS order, kinds with none left out.
  def self.kind_counts(counts)
    VOTE_KINDS.filter_map { |k| "#{k["key"]}:#{counts[k["key"]]}" if counts[k["key"]].positive? }.join(",")
  end

  # The Monday that starts a vote's week.
  def self.week_of(v)
    d = Date.parse(v["vote_date"])
    d - ((d.wday + 6) % 7)
  end

  def self.vote_volume(votes)
    return nil if votes.empty?

    week_of = method(:week_of)
    counts = Hash.new { |h, k| h[k] = Hash.new(0) }
    votes.each { |v| counts[[v["chamber"], week_of.call(v)]][vote_kind(v.dig("procedure", "key"))] += 1 }
    first, last = votes.map(&week_of).minmax
    weeks = first.step(last, 7).to_a
    top = counts.values.map { |c| c.values.sum }.max
    step = top > 50 ? 20 : top > 20 ? 10 : 5
    y_max = (top.to_f / step).ceil * step
    scale = VOLUME_HEIGHT.to_f / y_max

    chambers = CHAMBER_NAMES.filter_map do |chamber, name|
      totals = Hash.new(0)
      rows = weeks.each_with_index.map do |start, i|
        c = counts.fetch([chamber, start], Hash.new(0))
        y = VOLUME_HEIGHT.to_f
        segments = VOTE_KINDS.filter_map do |k|
          n = c.fetch(k["key"], 0)
          next if n.zero?

          totals[k["key"]] += n
          h = n * scale
          y -= h
          # A 1px surface gap above each segment; a single roll call stays visible,
          # rising from the segment's bottom so it never drops below the baseline.
          height = [h - 1, 1].max
          { "kind" => k["key"], "y" => [y + h - height, 0].max.round(1), "h" => height.round(1) }
        end
        total = c.values.sum
        parts = VOTE_KINDS.filter_map { |k| "#{k["label"]} #{c[k["key"]]}" if c[k["key"]].positive? }
        { "start" => start.iso8601, "x" => i * VOLUME_SLOT, "total" => total, "segments" => segments,
          "counts" => VOTE_KINDS.to_h { |k| [k["key"], c.fetch(k["key"], 0)] },
          "head" => "#{name} · week of #{Filters.ap_date(start)}", "kind_counts" => kind_counts(c),
          "summary" => "Week of #{Filters.ap_date(start)}: " +
            (total.zero? ? "no roll calls" : "#{total} roll call#{"s" unless total == 1} · #{parts.join(" · ")}") }
      end
      next if totals.empty?

      { "chamber" => chamber, "name" => name, "weeks" => rows, "total" => totals.values.sum,
        "totals" => VOTE_KINDS.to_h { |k| [k["key"], totals[k["key"]]] } }
    end

    {
      "kinds" => VOTE_KINDS.map { |k| k.slice("key", "label") },
      "chambers" => chambers, "width" => weeks.size * VOLUME_SLOT, "height" => VOLUME_HEIGHT,
      "first_week" => first.iso8601, "last_week" => last.iso8601,
      # Gridlines and their labels, bottom first; y in chart units from the top.
      "y_ticks" => (0..y_max).step(step).map { |n| { "value" => n, "y" => (VOLUME_HEIGHT - n * scale).round(1) } },
      # A tick at the week holding each month's 1st; January (with its year) and July are labeled.
      "x_ticks" => weeks.each_with_index.filter_map do |start, i|
        month = start + 6
        next unless month.day <= 7

        label = { 1 => "Jan. #{month.year}", 7 => "July" }[month.month]
        { "pct" => (100.0 * i / weeks.size).round(2), "label" => label }
      end
    }
  end

  # The caucuses, in the site's party order, and the prefix of their Yea and
  # Nay counts in votes.json (d_caucus_yeas).
  PARTY_KEYS = { "D" => "d", "R" => "r" }.freeze

  # A caucus's majority position from its Yeas and Nays: "yes", "no", or nil
  # on an even split (0-0 included), as int_caucus_majority decides it.
  def self.caucus_majority(yeas, nays)
    yeas > nays ? "yes" : nays > yeas ? "no" : nil
  end

  # Where the two caucuses' majorities stood on a roll call: "opposite" or
  # "same", or nil without a yes-or-no result or when either caucus had no
  # majority position (an even split, no Yea or Nay votes). The one definition
  # behind /votes/parties/, the /votes/ filter and the /policy-areas/ table.
  def self.caucus_sides(v)
    return nil if v["carried"].nil?

    d, r = PARTY_KEYS.values.map { |key| caucus_majority(v["#{key}_caucus_yeas"].to_i, v["#{key}_caucus_nays"].to_i) }
    return nil unless d && r

    d == r ? "same" : "opposite"
  end

  def self.share(part, whole)
    whole.positive? ? (100.0 * part / whole).round(1) : nil
  end

  # One row of the party majorities page: the roll calls given, counted for
  # both caucuses (independents with the caucus they belong to, as the export
  # counts them).
  # - opposed / agreed: roll calls with a yes-or-no result on which both
  #   caucuses had a majority position, on opposite sides or the same side.
  # - matched: of the opposed ones, those where the caucus's majority
  #   position matched the result (Yea when the question carried, Nay when it
  #   didn't). Exactly one caucus matches on each, so the two add up to opposed.
  # - with / cast: of the caucus's Yea and Nay votes on roll calls where it had
  #   a majority position, those cast with that majority (the basis of member
  #   pages' with_party_majority_pct).
  def self.party_row(kind, votes)
    opposed = agreed = 0
    matched = Hash.new(0)
    with = Hash.new(0)
    cast = Hash.new(0)
    votes.each do |v|
      maj = PARTY_KEYS.to_h do |p, key|
        yeas = v["#{key}_caucus_yeas"].to_i
        nays = v["#{key}_caucus_nays"].to_i
        m = caucus_majority(yeas, nays)
        if m
          with[p] += [yeas, nays].max
          cast[p] += yeas + nays
        end
        [p, m]
      end
      sides = caucus_sides(v)
      next unless sides

      if sides == "same"
        agreed += 1
      else
        opposed += 1
        won = v["carried"] ? "yes" : "no"
        matched[maj.key(won)] += 1
      end
    end
    { "key" => kind["key"], "label" => kind["label"], "roll_calls" => votes.size,
      "opposed" => opposed, "agreed" => agreed,
      "parties" => PARTY_KEYS.keys.map do |p|
        { "party" => p, "name" => "#{CAUCUS_NAMES[p]} caucus",
          "matched" => matched[p], "matched_pct" => share(matched[p], opposed),
          "with" => with[p], "cast" => cast[p], "with_pct" => share(with[p], cast[p]) }
      end }
  end

  # /votes/parties/: for the newest Congress with roll calls, by chamber, a row
  # for all its roll calls and one per kind of vote that has any (VOTE_KINDS
  # order). Nil with no votes, or before the export carries each caucus's Yeas
  # and Nays.
  def self.party_majorities(votes)
    return nil unless votes.any? { |v| v.key?("d_caucus_yeas") }

    congress = votes.map { |v| v["congress"].to_i }.max
    list = votes.select { |v| v["congress"].to_i == congress }
    chambers = CHAMBER_NAMES.filter_map do |chamber, name|
      cv = list.select { |v| v["chamber"] == chamber }
      next if cv.empty?

      by_kind = cv.group_by { |v| vote_kind(v.dig("procedure", "key")) }
      rows = [party_row({ "key" => "all", "label" => "All roll calls" }, cv)] +
             VOTE_KINDS.filter_map { |k| party_row(k, by_kind[k["key"]]) if by_kind[k["key"]] }
      { "chamber" => chamber, "name" => name, "rows" => rows }
    end
    dates = list.map { |v| v["vote_date"] }
    { "congress" => congress, "first_date" => dates.min, "last_date" => dates.max, "chambers" => chambers }
  end

  # Every roll call, newest first, in the short form /activity/
  # fetches (/activity/rollcalls.json) to list a clicked bar's roll calls:
  # week ("w", a Monday), chamber, policy area row ("a", nil before the export
  # carries policy_area) and kind to filter by, plus what each line shows.
  # activity.js writes these as text, never HTML.
  def self.activity_votes(votes)
    with_areas = votes.any? { |v| v.key?("policy_area") }
    votes.map do |v|
      question = [v["question"], (v["measure_label"] unless v["question"].to_s.include?(v["measure_label"].to_s))].compact.join(" · ")
      # The title line, as vote pages show it; with no title (a Speaker election),
      # the question is the title and isn't repeated above it ("q" nil).
      title = [v["measure_title"], v["vote_title"]].find { |t| !t.to_s.strip.empty? }
      { "u" => v["url"], "c" => v["chamber"], "w" => week_of(v).iso8601,
        "a" => with_areas ? policy_row(v) : nil, "k" => vote_kind(v.dig("procedure", "key")),
        "d" => Filters.ap_date(v["vote_date"]), "r" => v["roll_number"],
        "q" => title && question, "t" => title || question, "s" => v["result_label"] }
    end
  end

  # Rows on the policy area chart for votes that can't have a policy area,
  # listed after the areas themselves.
  NO_AREA = ["Nominations", "No bill recorded", "Not yet assigned"].freeze

  # A vote's row on the policy area chart: the CRS policy area of its bill;
  # nominations (PN numbers, including cloture on them) and votes that record
  # no bill have their own rows, as do bills CRS hasn't assigned an area yet.
  def self.policy_row(v)
    return v["measure_number"].to_s.start_with?("PN") ? "Nominations" : "No bill recorded" unless v["bill_type"]

    v["policy_area"].to_s.empty? ? "Not yet assigned" : v["policy_area"]
  end

  # Roll calls by policy area and chamber, stacked by kind of vote, for the
  # /activity/. Areas run from most roll calls in both chambers to
  # fewest; both chambers share one scale (width in percent of the largest
  # chamber's area). The NO_AREA rows have no subject to compare, so they're
  # counted ("other") rather than drawn, where a long Nominations row would
  # flatten every area; the table lists all rows. Nil until the export
  # carries policy_area, or when no vote has an area to draw.
  def self.policy_volume(votes)
    return nil unless votes.any? { |v| v.key?("policy_area") }

    counts = Hash.new { |h, k| h[k] = Hash.new(0) }
    votes.each { |v| counts[[policy_row(v), v["chamber"]]][vote_kind(v.dig("procedure", "key"))] += 1 }
    rows = counts.keys.map(&:first).uniq
    total = ->(row, chamber = nil) { counts.sum { |(r, c), k| r == row && (chamber.nil? || c == chamber) ? k.values.sum : 0 } }
    areas = (rows - NO_AREA).sort_by { |r| [-total.call(r), r] }
    return nil if areas.empty?

    other = NO_AREA & rows
    max = counts.reject { |(r, _), _| NO_AREA.include?(r) }.values.map { |k| k.values.sum }.max || 1
    present = CHAMBER_NAMES.select { |chamber, _| counts.keys.any? { |(_, c)| c == chamber } }

    drawn = counts.reject { |(r, _), _| NO_AREA.include?(r) }.values.flat_map(&:keys).uniq
    {
      # The legend: only kinds some area's bar has (nominations have no bill, so no area).
      "kinds" => VOTE_KINDS.select { |k| drawn.include?(k["key"]) }.map { |k| k.slice("key", "label") },
      "area_count" => areas.size,
      "other" => other.map do |row|
        { "area" => row, "counts" => present.filter_map { |c, name| "#{name} #{total.call(row, c)}" if total.call(row, c).positive? }.join(", ") }
      end,
      "chambers" => present.map do |chamber, name|
        { "chamber" => chamber, "name" => name, "rows" => areas.map do |row|
          c = counts.fetch([row, chamber], Hash.new(0))
          n = c.values.sum
          parts = VOTE_KINDS.filter_map { |k| "#{k["label"]} #{c[k["key"]]}" if c[k["key"]].positive? }
          { "area" => row, "total" => n, "pct" => (100.0 * n / max).round(2),
            "head" => "#{row} · #{name}", "kind_counts" => kind_counts(c),
            "segments" => VOTE_KINDS.filter_map do |k|
              { "kind" => k["key"], "pct" => (100.0 * c[k["key"]] / n).round(2) } if c[k["key"]].positive?
            end,
            "summary" => "#{row}, #{name}: " +
              (n.zero? ? "no roll calls" : "#{n} roll call#{"s" unless n == 1} · #{parts.join(" · ")}") }
        end }
      end,
      # The text version: one row per area, both chambers, then the NO_AREA rows.
      "table" => (areas + other).map { |row| { "area" => row, "house" => total.call(row, "house"), "senate" => total.call(row, "senate"), "total" => total.call(row) } }
    }
  end

  # ---- Home page modules ----
  # Each list holds its first rows from each chamber, so the chamber tabs
  # still fill it; the page shows HOME_ROWS[key] at a time (data-limit).

  HOME_ROWS = { "closest" => 3, "against" => 3 }.freeze
  HOME_DAYS = 30 # closest votes: the days ending on the newest vote's date
  HOME_WEEKS = 26 # this week's chart: weeks shown, ending with the newest
  SHARE_WORDS = { "1/2" => "a majority of those voting", "2/3" => "two-thirds of those voting",
                  "3/5" => "three-fifths of senators" }.freeze

  # The first n rows of each chamber, in the order given.
  def self.per_chamber(rows, n)
    seen = Hash.new(0)
    rows.select { |r| (seen[r["vote"]["chamber"]] += 1) <= n }
  end

  # Votes whose Yeas came nearest the Yeas needed to carry them (yeas_needed),
  # nearest first, then newest, with the words each vote recorded (Yea or
  # Aye). A tie the Vice President broke counts as nearest: yeas_needed
  # leaves the tie-breaking vote out, and the page names the tie-break
  # instead. Nil until the export carries yeas_needed.
  def self.closest_votes(votes, views = {}, n = HOME_ROWS["closest"])
    return nil unless votes.any? { |v| v.key?("yeas_needed") }

    through = votes.map { |v| Date.parse(v["vote_date"]) }.max
    since = through - (HOME_DAYS - 1)
    rows = votes.each_with_index.filter_map do |v, i|
      next unless v["yeas_needed"] && Date.parse(v["vote_date"]) >= since

      cast = v["yea_count"] + v["nay_count"]
      gap = v["tie_breaker_by"] ? 0 : (v["yea_count"] - v["yeas_needed"]).abs
      { "vote" => v, "gap" => gap, "order" => i,
        "needed" => v["yeas_needed"], "share" => SHARE_WORDS[v["required_share"]],
        "words" => views.dig(v["vote_id"], "words") || { "yes" => "Yea", "no" => "Nay" },
        "yea_pct" => (100.0 * v["yea_count"] / cast).round(1),
        "tick_pct" => [100.0 * v["yeas_needed"] / cast, 100].min.round(1) }
    end
    rows.sort_by! { |r| [r["gap"], r["order"]] }
    # "Oct. 14 through Nov. 12, 2026"; the first year too when they differ.
    from = Filters.ap_date(since)
    from = from.delete_suffix(", #{since.year}") if since.year == through.year
    { "since" => since.iso8601, "through" => through.iso8601,
      "range" => "#{from} through #{Filters.ap_date(through)}",
      "rows" => per_chamber(rows, n).map { |r| r.except("gap", "order") } }
  end

  # Votes the bot posts on which any member voted against their party's
  # majority, newest first, with the members' names when there are 1 to 5
  # (the bot's party-break line). Nil until the export carries bot_posts.
  def self.against_votes(votes, views, n = HOME_ROWS["against"])
    return nil unless votes.any? { |v| v.key?("bot_posts") }

    rows = votes.filter_map do |v|
      next unless v["bot_posts"] && v["against_party_majority_count"].to_i.positive?

      against = views.dig(v["vote_id"], "against") || []
      { "vote" => v, "count" => v["against_party_majority_count"],
        "names" => against.size.between?(1, 5) ? against : [] }
    end
    per_chamber(rows, n)
  end

  # The status board's breakdown screens: in each chamber (House, then Senate),
  # one per vote the bot posts (votes that decide a measure) taken on the build
  # date (`now`), in the order taken; on a day with none, just the newest one.
  # Only votes with a party grid count. Each is the vote's view, plus its
  # screen name and a caption: the newest keeps the chamber's name (so
  # ?screen=house still pins the latest), earlier ones add the roll number.
  # Empty until the export carries bot_posts.
  def self.board_breakdowns(votes, views, now)
    day = now.to_date.to_s
    %w[house senate].flat_map do |chamber|
      posted = votes.filter_map do |v|
        next unless v["chamber"] == chamber && v["bot_posts"]

        view = views[v["vote_id"]]
        view if view && !view["party_grid"].empty?
      end
      today = posted.select { |view| view["vote"]["vote_date"] == day }.reverse # the export is newest first
      breakdown_screens(chamber, today.empty? ? posted.first(1) : today, today.size)
    end
  end

  def self.breakdown_screens(chamber, shown, count)
    name = CHAMBER_NAMES[chamber]
    shown.each_with_index.map do |view, i|
      v = view["vote"]
      newest = i == shown.size - 1
      caption =
        if count.zero? then "The #{name}'s latest vote that decides a measure, the kind posted on Bluesky."
        elsif count == 1 then "The #{name}'s vote on #{Filters.ap_date(v["vote_date"])} that decides a measure, the kind posted on Bluesky."
        else "The #{name}'s #{Filters.ordinal(i + 1)} of #{count} votes on #{Filters.ap_date(v["vote_date"])} " \
             "that decide a measure, the kind posted on Bluesky, in the order taken."
        end
      screen = view.merge("screen" => newest ? chamber : "#{chamber}-#{v["roll_number"]}", "caption" => caption)
      if chamber == "senate" && view["by_party"]
        screen["party_grid"] = board_senate_grid(view["by_party"], view["words"])
      end
      screen
    end
  end

  # The Senate's party grid for the status board: rows of BOARD_SENATE_GRID_COLS,
  # with any party whose block fits on one row moved after the others (keeping
  # their order), so it sits under the larger blocks instead of between them.
  def self.board_senate_grid(by_party, words)
    grid = party_grid(by_party, words, BOARD_SENATE_GRID_COLS)
    one_row = ->(g) { g["height"] < GRID_PITCH }
    grid.reject(&one_row) + grid.select(&one_row)
  end

  # "Updated 3:05 p.m. ET, Nov. 30, 2026": when the site was built (site.time, Eastern).
  def self.updated_label(t) = "Updated #{clock_label(t.to_datetime)} ET, #{Filters.ap_date(t)}"

  # The newest week's roll calls by chamber, with bars for the HOME_WEEKS
  # weeks ending with it (heights in percent of the tallest), from vote_volume.
  def self.home_week(vol, weeks = HOME_WEEKS)
    return nil unless vol

    shown = vol["chambers"].map { |c| [c, c["weeks"].last(weeks)] }
    return nil if shown.empty?

    top = [shown.flat_map { |_, w| w.map { |x| x["total"] } }.max.to_i, 1].max
    first = shown.first[1].first["start"]
    {
      "start" => vol["last_week"], "first" => first,
      "chambers" => shown.map do |c, w|
        { "chamber" => c["chamber"], "name" => c["name"], "total" => w.last["total"],
          "label" => "#{c["name"]} roll calls per week, week of #{Filters.ap_date(first)} " \
                     "to week of #{Filters.ap_date(vol["last_week"])}: #{w.map { |x| x["total"] }.join(", ")}",
          "bars" => w.map { |x| { "pct" => (100.0 * x["total"] / top).round(1) } } }
      end
    }
  end

  MEMBER_AREAS = 8

  # "Health" -> "health", "Armed Forces and National Security" -> "armed-forces-and-national-security".
  def self.area_slug(area) = area.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")

  # A member's bill list by CRS policy area, most first (ties by name), with bills
  # CRS hasn't assigned an area yet last. The first n rows show; the rest sit under
  # "more", unless that's only one or two. Each row's slug is the filter value its bills carry (b["area_slug"]),
  # and pct sizes its bar against the largest area.
  def self.member_areas(bills, n = MEMBER_AREAS)
    return nil if bills.nil? || bills.empty?

    counts = Hash.new(0)
    bills.each do |b|
      b["area"] = b["policy_area"].to_s.empty? ? "Not yet assigned" : b["policy_area"]
      b["area_slug"] = area_slug(b["area"])
      counts[b["area"]] += 1
    end
    unassigned = counts.delete("Not yet assigned")
    rows = counts.sort_by { |a, c| [-c, a] }
    rows << ["Not yet assigned", unassigned] if unassigned
    top = rows.map(&:last).max
    rows = rows.map { |a, c| { "area" => a, "slug" => area_slug(a), "count" => c, "pct" => (100.0 * c / top).round(1) } }
    # Folding away one or two areas saves no room.
    n = rows.size if rows.size <= n + 2
    { "shown" => rows.first(n), "more" => rows.drop(n) }
  end

  # The rows of our own in a member's votes by policy area (member_policy_area_stats),
  # linked to their dictionary entries; CRS areas link to their policy area page.
  VOTE_AREA_LINKS = { "rules" => "/how/dictionary/#rule", "nominations" => "/how/dictionary/#nomination" }.freeze

  # How a member voted by policy area in one Congress (members/{id}.json
  # votes_by_area): the export's rows, most roll calls first, with "Not yet assigned
  # by CRS" moved last. Each row links its area's page (only when one exists: its
  # slug is in area_slugs) or, for rules and nominations, the dictionary entry. The
  # first n rows show and the rest sit under "more", as in member_areas. nil when
  # the member has no such votes in that Congress.
  def self.member_vote_areas(groups, congress, area_slugs, n = MEMBER_AREAS)
    group = (groups || []).find { |g| g["congress"].to_i == congress.to_i }
    return nil if group.nil? || group["areas"].empty?

    rows = group["areas"].map do |a|
      url = if a["area_kind"] == "policy_area"
              policy_area_url(a["area"]) if area_slugs.include?(area_slug(a["area"]))
            else
              VOTE_AREA_LINKS[a["area_kind"]]
            end
      a.merge("url" => url)
    end
    rows = rows.reject { |a| a["area_kind"] == "unassigned" } + rows.select { |a| a["area_kind"] == "unassigned" }
    kinds = rows.map { |a| a["area_kind"] }
    n = rows.size if rows.size <= n + 2
    # Which rows of our own there are, so the notes explain only those.
    { "shown" => rows.first(n), "more" => rows.drop(n),
      "has_rules" => kinds.include?("rules"), "has_nominations" => kinds.include?("nominations") }
  end

  # How often a senator voted the same way as each senator from their state who
  # served at the same time, in one Congress (members/{id}.json agreement): the
  # export's colleagues, most roll calls both voted on first, each with the
  # colleague's name, party and page. A colleague not on the site is left out. nil
  # when there is none (House members, or a senator with no shared roll calls).
  def self.member_agreement(groups, congress, members_by_id)
    group = (groups || []).find { |g| g["congress"].to_i == congress.to_i }
    rows = (group ? group["colleagues"] : []).filter_map do |c|
      colleague = members_by_id[c["bioguide_id"]]
      next unless colleague

      c.merge("name" => colleague["name"], "party" => colleague["party"], "url" => colleague["url"])
    end
    rows.empty? ? nil : rows
  end

  # ---- Policy area pages ----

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

  # Congress.gov's names for each kind of measure.
  BILL_TYPE_NAMES = {
    "hr" => "House bill", "s" => "Senate bill", "hres" => "House resolution", "sres" => "Senate resolution",
    "hjres" => "House joint resolution", "sjres" => "Senate joint resolution",
    "hconres" => "House concurrent resolution", "sconres" => "Senate concurrent resolution"
  }.freeze

  # "/bills/119/hr-1234/" for a vote on a bill or resolution, or nil for one on
  # no bill (a nomination, a quorum call) or with a type or number that won't
  # make a safe address.
  def self.bill_url(v)
    type, number = v["bill_type"].to_s, v["bill_number"].to_s
    return nil unless BILL_TYPE_NAMES.key?(type) && number.match?(/\A[1-9]\d*\z/) &&
                      v["congress"].is_a?(Integer) && v["congress"].positive?

    "/bills/#{v["congress"]}/#{type}-#{number}/"
  end

  # A page per bill or resolution with at least one roll call, at
  # Yan.bill_url, from its roll calls (any order) and each one's vote page view
  # (Yan.vote_view). Title, latest action, sponsor, path and CRS summary come
  # from its latest roll call, whose file is the freshest; a blank title or a
  # missing latest action falls back to the next newest roll call that has one.
  # The roll calls on it, both chambers, run in date order (Yan.measure_rows).
  def self.bill_page(list, views)
    newest = list.sort_by { |v| vote_order(v) }.reverse
    latest = newest.first
    view = views[latest["vote_id"]] || {}
    title = newest.map { |v| v["measure_title"].to_s.strip }.find { |t| !t.empty? }
    action = newest.find { |v| !v["latest_action_text"].to_s.strip.empty? }
    action_date = action && begin
      Date.iso8601(action["latest_action_date"]) if action["latest_action_date"].is_a?(String)
    rescue Date::Error
      nil
    end
    rows = measure_rows(list, views)
    counts = rows.map { |r| r["chamber"] }.tally
    { "url" => bill_url(latest), "congress" => latest["congress"], "label" => latest["measure_label"],
      "type_name" => BILL_TYPE_NAMES[latest["bill_type"]], "title" => title, "vote" => latest,
      "sponsor" => view["sponsor"], "introduced_date" => latest["introduced_date"],
      "cosponsor_count" => latest["cosponsor_count"], "policy_area_page" => latest["policy_area_page"],
      "latest_action" => action && { "text" => action["latest_action_text"].strip, "date" => action_date },
      "bill_path" => view["bill_path"], "summary" => view["summary"],
      "measure_votes" => { "rows" => rows, "house" => counts.fetch("House", 0), "senate" => counts.fetch("Senate", 0) } }
  end

  # The kinds of resolution _data/member_resolutions.yml may list, each with
  # the explainer its member-page entry links (the censure page also defines
  # a reprimand).
  RESOLUTION_KINDS = {
    "censure" => { "url" => "/how/censure/", "label" => "How censure works" },
    "reprimand" => { "url" => "/how/censure/", "label" => "How censure works" },
    "expulsion" => { "url" => "/how/expulsion/", "label" => "How expulsion works" }
  }.freeze

  # Resolutions about a member, from the hand-kept _data/member_resolutions.yml
  # (each entry names a resolution and the member it is about), by bioguide ID:
  # each resolution's label, title, bill page, explainer and every roll call on
  # it in date order (Yan.measure_rows), newest resolution first. Call after
  # each vote's url and view are set. A malformed or repeated entry stops the
  # build. One whose resolution has no roll call in the export (a trimmed local
  # export) is left out; the data check (data_test.rb) fails on it against the
  # full export, as on a bioguide ID that isn't a member's.
  def self.member_resolutions(entries, votes, views)
    by_bill = votes.select { |v| v["bill_url"] }.group_by { |v| v["bill_url"] }
    seen = {}
    out = {}
    (entries || []).each_with_index do |e, i|
      url = member_resolution_url(e, i)
      raise ArgumentError, "member_resolutions.yml entry #{i + 1}: listed twice" if seen[[url, e["bioguide_id"]]]

      seen[[url, e["bioguide_id"]]] = true
      list = by_bill[url] or next
      newest = list.sort_by { |v| vote_order(v) }.reverse
      title = newest.map { |v| v["measure_title"].to_s.strip }.find { |t| !t.empty? }
      (out[e["bioguide_id"]] ||= []) << {
        "url" => url, "label" => newest.first["measure_label"], "title" => title,
        "more" => RESOLUTION_KINDS[e["kind"]], "rows" => measure_rows(list, views), "order" => vote_order(newest.first)
      }
    end
    out.each_value do |rs|
      rs.sort_by! { |r| r["order"] }.reverse!
      rs.each { |r| r.delete("order") }
    end
  end

  # An entry's bill page address (Yan.bill_url), or ArgumentError naming the
  # entry (counted from 1) and the field that's wrong.
  def self.member_resolution_url(e, i)
    where = "member_resolutions.yml entry #{i + 1}"
    raise ArgumentError, "#{where}: not a mapping" unless e.is_a?(Hash)

    bad = []
    bad << "congress" unless e["congress"].is_a?(Integer) && e["congress"].positive?
    bad << "bill_type" unless %w[hres sres].include?(e["bill_type"])
    bad << "bill_number" unless e["bill_number"].is_a?(Integer) && e["bill_number"].positive?
    bad << "kind" unless RESOLUTION_KINDS.key?(e["kind"])
    bad << "bioguide_id" unless e["bioguide_id"].is_a?(String) && e["bioguide_id"].match?(/\A[A-Z]\d{6}\z/)
    raise ArgumentError, "#{where}: bad #{bad.join(", ")}" unless bad.empty?

    bill_url(e)
  end

  # "2026-03" for a vote.
  def self.month_of(v) = v["vote_date"].to_s[0, 7]

  # Each chamber and Congress's months, first roll call to last, as "YYYY-MM",
  # including months with none (an August recess).
  def self.chamber_months(votes)
    votes.group_by { |v| [v["chamber"], v["congress"].to_i] }.transform_values do |vs|
      month_span(vs.map { |v| month_of(v) })
    end
  end

  # Every "YYYY-MM" from the earliest of these to the latest.
  def self.month_span(months)
    first, last = months.map { |ym| Date.parse("#{ym}-01") }.minmax
    span = []
    while first <= last
      span << first.strftime("%Y-%m")
      first = first.next_month
    end
    span
  end

  # The months of every chamber a member has roll calls from in one Congress (two
  # for a member who moved between them), so their month charts count what their
  # Congress totals count. nil when none of those chambers has months.
  def self.member_chamber_months(list, months, congress)
    spans = list.map { |p| p["vote"]["chamber"] }.uniq.flat_map { |c| months[[c, congress]] || [] }
    spans.empty? ? nil : month_span(spans)
  end

  # A member's roll calls per month in one Congress: cast (any response but Not
  # Voting) and missed, over all of the given months, so a month before they took
  # office or with no roll calls shows none. Heights are percent of this member's
  # busiest month; labels name January and the first month's year.
  def self.member_months(list, months)
    return nil if months.nil? || list.empty?

    counts = Hash.new { |h, k| h[k] = { "cast" => 0, "missed" => 0 } }
    list.each { |p| counts[month_of(p["vote"])][p["position"] == "Not Voting" ? "missed" : "cast"] += 1 }
    top = [counts.values.map { |c| c["cast"] + c["missed"] }.max.to_i, 1].max
    rows = months.each_with_index.map do |ym, i|
      c = counts.fetch(ym, { "cast" => 0, "missed" => 0 })
      month_label(ym, i).merge("cast" => c["cast"], "missed" => c["missed"], "total" => c["cast"] + c["missed"],
                               "cast_pct" => (100.0 * c["cast"] / top).round(1),
                               "missed_pct" => (100.0 * c["missed"] / top).round(1))
    end
    { "months" => rows, "max" => top, "first" => rows.first["name"], "last" => rows.last["name"] }
  end

  # A member's Yea or Nay votes per month in one Congress where their caucus had a
  # majority (the basis of with_party_majority_pct): with that majority and against it,
  # over all of the given months. Each month is shown in full (percent of its own
  # votes), so months compare by rate; the counts go in the table. nil when no month
  # has such a vote.
  def self.member_majority_months(list, months)
    return nil if months.nil?

    counts = Hash.new { |h, k| h[k] = { "with" => 0, "against" => 0 } }
    list.each do |p|
      next unless p["majority"] && %w[yes no].include?(position_kind(p["position"]))

      counts[month_of(p["vote"])][p["against"] ? "against" : "with"] += 1
    end
    return nil if counts.empty?

    rows = months.each_with_index.map do |ym, i|
      c = counts.fetch(ym, { "with" => 0, "against" => 0 })
      total = c["with"] + c["against"]
      with_pct = total.zero? ? 0.0 : (100.0 * c["with"] / total).round(1)
      # Any vote against keeps a sliver for it, so the column doesn't round to 100% and overflow.
      with_pct = [with_pct, 99.9].min if c["against"].positive?
      month_label(ym, i).merge("with" => c["with"], "against" => c["against"], "total" => total,
                               "with_pct" => with_pct, "against_pct" => total.zero? ? 0.0 : (100 - with_pct).round(1))
    end
    { "months" => rows, "first" => rows.first["name"], "last" => rows.last["name"] }
  end

  # The caucus phrase a member's party-majority tile uses: the party for a D or R,
  # and for an independent the caucus they had on their counted votes (each vote's
  # caucus is as of its date), or, if that changed during the Congress, "the caucus
  # they belonged to at the time". Without counted votes, their current caucus; with
  # no caucus known at all, "the party".
  def self.majority_basis(m, list)
    return "the party" unless m["party"] == "I"

    caucuses = list.filter_map { |p| p["caucus"] if p["majority"] }.uniq
    return "the caucus they belonged to at the time" if caucuses.size > 1

    code = caucuses.first || m["caucus_party"]
    return "the party" if code.to_s.empty?

    "the #{CAUCUS_NAMES.fetch(code, code)} caucus"
  end

  ACTIVITY_WEEKS = 8 # the latest weeks with activity on a member page
  ACTIVITY_SHOWN = 4 # of those, shown before "Show more" (member-activity.js)

  # A week's counts line: "12 votes · 1 introduced · 4 cosponsored", none left out;
  # "2 votes against majority" for a week listed only for those votes.
  # member-activity.js writes the same line for the rows a filter leaves.
  def self.activity_counts(rows, against_only: false)
    votes = rows.count { |r| r["type"] == "vote" }
    return "#{votes} #{votes == 1 ? "vote" : "votes"} against majority" if against_only

    parts = []
    parts << "#{votes} #{votes == 1 ? "vote" : "votes"}" if votes.positive?
    %w[introduced cosponsored].each do |t|
      n = rows.count { |r| r["type"] == t }
      parts << "#{n} #{t}" if n.positive?
    end
    parts.join(" · ")
  end

  # A member's activity feed, newest week (Monday) first: their votes (list, newest
  # first, as for the page), the bills they introduced and the bills they cosponsored
  # on the date they signed on (a cosponsorship with no date yet is left out). The
  # latest ACTIVITY_WEEKS weeks with any activity are listed in full ("recent"); before
  # those, a week with votes against their caucus majority lists only those, so the
  # Against majority filter reaches back through all their votes.
  def self.member_activity(list, sponsored, cosponsored)
    order = { "vote" => 0, "introduced" => 1, "cosponsored" => 2 }
    rows = list.map { |p| { "type" => "vote", "date" => p["vote"]["vote_date"].to_s, "vote" => p["vote"], "p" => p } }
    rows += sponsored.filter_map { |b| { "type" => "introduced", "date" => b["introduced_date"], "bill" => b } if b["introduced_date"] }
    rows += cosponsored.filter_map { |b| { "type" => "cosponsored", "date" => b["cosponsored_date"], "bill" => b } if b["cosponsored_date"] }
    rows.each_with_index { |r, i| r["i"] = i }
    # Newest date first; on one day votes (in record order), then introduced, then cosponsored.
    rows.sort_by! { |r| [-Date.parse(r["date"]).jd, order[r["type"]], r["i"]] }
    weeks = rows.chunk { |r| week_of("vote_date" => r["date"]) }.to_a
    weeks.each_with_index.filter_map do |(monday, week_rows), i|
      recent = i < ACTIVITY_WEEKS
      week_rows = week_rows.select { |r| r["p"] && r["p"]["against"] } unless recent
      next if week_rows.empty?

      week_rows.each do |r|
        r.delete("i")
        r["kinds"] = r["p"] && r["p"]["against"] ? "vote against" : r["type"]
      end
      { "week" => monday.to_s, "label" => "Week of #{Filters.ap_date(monday)}", "recent" => recent,
        "counts" => activity_counts(week_rows, against_only: !recent), "rows" => week_rows }
    end
  end

  # A month chart column's labels for "YYYY-MM", the i-th month shown: its name
  # ("Oct. 2025"), initial, and year on January and the first month.
  def self.month_label(ym, i)
    year, month = ym.split("-").map(&:to_i)
    name = Filters::AP_MONTHS[month - 1]
    { "month" => ym, "name" => "#{name} #{year}", "initial" => name[0], "year" => (month == 1 || i.zero?) ? year : nil }
  end

  # trends.json's margin ranges: roll calls by how many members would have had to
  # vote the other way to change the result, fewest first, with their labels.
  TREND_MARGINS = [["margin_1_votes", "1 member"], ["margin_2_5_votes", "2 to 5 members"],
                   ["margin_6_10_votes", "6 to 10 members"], ["margin_11_25_votes", "11 to 25 members"],
                   ["margin_over_25_votes", "More than 25 members"]].freeze

  TREND_COUNTS = (%w[roll_calls both_majorities_votes majorities_opposed_votes majorities_agreed_votes
                     member_positions not_voting_positions margin_votes] + TREND_MARGINS.map(&:first)).freeze

  # One band per margin range for a month's (or a chamber's total) counts: its
  # label, count, and share of the roll calls with a margin, to one decimal.
  def self.trend_margin_bands(counts)
    all = counts["margin_votes"]
    TREND_MARGINS.each_with_index.map do |(key, label), b|
      { "band" => b + 1, "label" => label, "count" => counts[key],
        "pct" => all.zero? ? 0.0 : (100.0 * counts[key] / all).round(1) }
    end
  end

  # trends.json's months (the vote_trends_monthly mart), for /trends/; nil before
  # the first export. One series per chamber, House first: every month from its
  # first roll call to its last, months with none included, each month's counts
  # summed across Congresses (January of a new Congress can have the old one's
  # roll calls too). Party majorities: each column is full height, the opposite-
  # sides share solid and the same-side share an open box on top, so months compare
  # by share. Not Voting: each column's height is that month's share of member
  # positions, out of "top", the highest month of either chamber rounded up to a
  # whole percent, so both chambers' charts share one scale. Margins: each column
  # is full height, one band per range (fewest members at the bottom), each that
  # month's share of the roll calls with a margin. "margins" is false until the
  # export carries the margin counts, and the page then says so.
  def self.trends(months)
    return nil if months.nil? || months.empty?

    zero = TREND_COUNTS.to_h { |k| [k, 0] }
    sums = months.group_by { |m| m["chamber"] }.transform_values do |rows|
      rows.group_by { |m| m["month"].to_s[0, 7] }.transform_values do |ms|
        TREND_COUNTS.to_h { |k| [k, ms.sum { |m| m[k].to_i }] }
      end
    end
    share = ->(c) { c["member_positions"].zero? ? nil : 100.0 * c["not_voting_positions"] / c["member_positions"] }
    top = [sums.slice(*CHAMBER_NAMES.keys).values.flat_map { |s| s.values.filter_map(&share) }.max.to_f.ceil, 1].max

    chambers = CHAMBER_NAMES.keys.filter_map do |chamber|
      next unless (s = sums[chamber])

      rows = month_span(s.keys).each_with_index.map do |ym, i|
        c = s.fetch(ym, zero)
        both = c["both_majorities_votes"]
        opposed_pct = both.zero? ? 0.0 : (100.0 * c["majorities_opposed_votes"] / both).round(1)
        # Either part keeps a sliver when it has any roll calls, so neither rounds away. The table
        # shows this value too: 1,999 of 2,000 reads 99.9%, not a 100.0% that hides the one.
        opposed_pct = opposed_pct.clamp(0.1, 99.9) if c["majorities_opposed_votes"].positive? && c["majorities_agreed_votes"].positive?
        nv = share.call(c)
        name = month_label(ym, i)["name"]
        majority_tip = if both.zero? then "#{name}: no roll calls with both majorities"
                       else "#{name}: #{with_commas(c["majorities_opposed_votes"])} on opposite sides, " \
                            "#{with_commas(c["majorities_agreed_votes"])} on the same side"
                       end
        not_voting_tip = if nv.nil? then "#{name}: no roll calls"
                         else "#{name}: #{with_commas(c["not_voting_positions"])} Not Voting of " \
                              "#{with_commas(c["member_positions"])} positions (#{nv.round(1)}%)"
                         end
        margin_bands = trend_margin_bands(c)
        margin_tip = if c["margin_votes"].zero? then "#{name}: no roll calls counted"
                     else "#{name}: " + margin_bands.map { |m| "#{with_commas(m["count"])} by #{m["label"].downcase}" }.join(", ")
                     end
        month_label(ym, i).merge(c).merge(
          "majority_tip" => majority_tip, "not_voting_tip" => not_voting_tip,
          "margin_bands" => margin_bands, "margin_tip" => margin_tip,
          "opposed_pct" => opposed_pct, "agreed_pct" => both.zero? ? 0.0 : (100 - opposed_pct).round(1),
          "not_voting_pct" => nv&.round(1), "not_voting_height" => nv ? (100.0 * nv / top).round(1) : 0.0
        )
      end
      { "chamber" => chamber, "name" => CHAMBER_NAMES[chamber], "months" => rows,
        "first" => rows.first["name"], "last" => rows.last["name"],
        "totals" => (totals = TREND_COUNTS.to_h { |k| [k, rows.sum { |r| r[k] }] }),
        "margin_totals" => trend_margin_bands(totals) }
    end
    { "chambers" => chambers, "not_voting_top" => top, "margins" => months.any? { |m| m.key?("margin_votes") } }
  end

  # The median of a list of numbers, to one decimal; nil for none.
  def self.median(xs)
    return nil if xs.empty?

    s = xs.sort
    mid = s.size / 2
    (s.size.odd? ? s[mid] : (s[mid - 1] + s[mid]) / 2.0).round(1)
  end

  # Per chamber, the members its medians count: those with roll calls in the given
  # Congress (their last), and at least a tenth as many as the member with the most,
  # so a few roll calls don't weigh the same as a full term. A share, not a fixed
  # number, so medians show from a Congress's first roll call.
  def self.median_members(members, congress)
    in_congress = members.select { |m| m["roll_calls"].to_i.positive? && m["last_congress"].to_i == congress.to_i }
    CHAMBER_NAMES.to_h do |chamber, _|
      ms = in_congress.select { |m| m["chamber"] == chamber }
      most = ms.map { |m| m["roll_calls"].to_i }.max
      [chamber, ms.select { |m| m["roll_calls"].to_i * 10 >= most }]
    end
  end

  # Per chamber, the median missed-votes and with-party-majority rates of its
  # median_members, so a profile can show one beside the member's own.
  def self.chamber_medians(members, congress)
    counted = median_members(members, congress)
    CHAMBER_NAMES.to_h do |chamber, name|
      ms = counted[chamber]
      [chamber, { "name" => name, "members" => ms.size,
                  "missed_votes_pct" => median(ms.map { |m| m["missed_votes_pct"].to_f }),
                  "with_party_majority_pct" => median(ms.filter_map { |m| m["with_party_majority_pct"]&.to_f }) }]
    end
  end

  # The counts /members/report-cards/ shows, in order. Each is ranked highest first.
  REPORT_CARD_MEASURES = [
    { "key" => "missed_votes_pct", "label" => "Votes missed", "pct" => true },
    { "key" => "with_party_majority_pct", "label" => "With party majority", "pct" => true },
    { "key" => "bills_sponsored", "label" => "Bills introduced" },
    { "key" => "bills_past_committee", "label" => "Past committee" },
    { "key" => "bills_passed_one_chamber", "label" => "Passed a chamber" },
    { "key" => "bills_became_law", "label" => "Became law" },
    { "key" => "cross_party_cosponsors_pct", "label" => "Cosponsors from another party", "pct" => true },
  ].freeze

  # Per chamber, a report card row for each member with roll calls in the given
  # Congress (their last), and each measure's rank within the chamber, highest
  # first. Only median_members are ranked, so a member who served a few weeks isn't
  # compared with full terms; the others are listed with their counts and no rank.
  # A tie shares the rank (two at 3rd, then 5th). A member with no value for a
  # measure (no sponsored list yet, or no cosponsors) has no rank in it.
  def self.report_cards(members, congress)
    counted = median_members(members, congress)
    CHAMBER_NAMES.to_h do |chamber, name|
      ranked = counted[chamber]
      ranked_ids = ranked.to_h { |m| [m["bioguide_id"], true] }
      values = REPORT_CARD_MEASURES.to_h do |measure|
        [measure["key"], ranked.filter_map { |m| m[measure["key"]] }.map(&:to_f)]
      end
      listed = members.select do |m|
        m["chamber"] == chamber && m["roll_calls"].to_i.positive? && m["last_congress"].to_i == congress.to_i
      end
      rows = listed.map do |m|
        is_ranked = ranked_ids.key?(m["bioguide_id"])
        cells = REPORT_CARD_MEASURES.map do |measure|
          value = m[measure["key"]]
          cell = { "value" => value }
          if is_ranked && !value.nil?
            vs = values[measure["key"]]
            cell["rank"] = 1 + vs.count { |x| x > value.to_f }
            cell["tied"] = vs.count(value.to_f) > 1
          end
          cell
        end
        { "member" => m, "ranked" => is_ranked, "cells" => cells }
      end
      [chamber, { "name" => name, "rows" => rows,
                  "out_of" => REPORT_CARD_MEASURES.map { |measure| values[measure["key"]].size },
                  "unranked" => rows.count { |r| !r["ranked"] } }]
    end
  end

  # One member's report card for their own page: their row of a chamber's
  # report_cards, with each measure's label and the number ranked in it, so the
  # page shows the same counts and ranks as /members/report-cards/.
  def self.member_report_card(card, row)
    items = REPORT_CARD_MEASURES.each_with_index.map do |measure, i|
      measure.slice("label", "pct").merge(row["cells"][i], "out_of" => card["out_of"][i])
    end
    { "chamber_name" => card["name"], "ranked" => row["ranked"], "items" => items }
  end

  # The tags src/yan/export/summary_html.py keeps, always bare (no attributes).
  SUMMARY_TAGS = %w[p ul ol li strong em b i br sub sup].freeze
  SUMMARY_TOKEN = %r{</?(?:#{SUMMARY_TAGS.join("|")})>|[<>]}

  # The vote page inserts a CRS summary as HTML. The pipeline's update job
  # already reduced it to SUMMARY_TAGS, but that job runs third-party code, so
  # the site build checks again: those bare tags pass, and any other < or >
  # is escaped, so nothing else in the data can become markup. Tags are also
  # balanced, so none reaches past the summary: a closing tag closes the tags
  # opened since its own (as a browser does), one with nothing to close is
  # escaped, and tags left open are closed at the end. Not a string, or not
  # valid UTF-8 (which would stop the build): no text.
  def self.summary_html(html)
    return nil unless html.is_a?(String) && html.valid_encoding?

    open = []
    out = html.gsub(SUMMARY_TOKEN) do |t|
      if (tag = t[%r{\A</(\w+)>\z}, 1])
        next "&lt;/#{tag}&gt;" unless (i = open.rindex(tag))

        open.slice!(i..).reverse.map { |o| "</#{o}>" }.join
      elsif (tag = t[/\A<(\w+)>\z/, 1])
        open << tag unless tag == "br"
        t
      else
        { "<" => "&lt;", ">" => "&gt;" }.fetch(t)
      end
    end
    out + open.reverse.map { |o| "</#{o}>" }.join
  end

  # Text that shows nothing: whitespace, NUL, every Unicode format character
  # (\p{Cf}: soft hyphen, zero-width space, non-joiner and joiner, the
  # direction marks, word joiner, the invisible operators U+2061 to U+2064,
  # the Mongolian vowel separator, byte order mark and the like), the
  # combining grapheme joiner and the variation selectors. The rule is the
  # category, so a character Unicode adds to it later needs no change here;
  # the two outside it are listed. A character that is only invisible by
  # context (a Hangul filler, say) is not included. A few format characters
  # do show (the Arabic number signs, U+0600 to U+0605); alone they are
  # no summary either.
  BLANK_CHAR = /[[:space:]\0\p{Cf}\u034F\uFE00-\uFE0F]/

  # The named entities that make only whitespace or nothing visible. A
  # numeric entity is blank when the character it names is (blank_entity?).
  BLANK_NAMED_ENTITY = /&(?:nbsp|ensp|emsp|thinsp|zwnj|zwj|shy|lrm|rlm);/i
  NUMERIC_ENTITY = /&#(?:(\d+)|[xX](\h+));/

  # True when html holds no text: only tags, blank characters and blank
  # entities, which reads as no summary.
  def self.blank_html?(html)
    decoded = html.gsub(NUMERIC_ENTITY) do |entity|
      code = $1 ? $1.to_i : $2.to_i(16)
      char = code.chr(Encoding::UTF_8) if code <= 0x10FFFF
      char&.valid_encoding? && char.match?(BLANK_CHAR) ? char : entity
    rescue RangeError
      entity
    end
    decoded.match?(%r{\A(?:#{BLANK_CHAR}|</?\w+>|#{BLANK_NAMED_ENTITY})*\z})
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

    {
      "vote" => vote, "words" => words, "sponsor" => sponsor, "tally" => tally, "has_other" => !other.empty?,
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
      data["title"] = bill["title"] ? "#{bill["label"]}: #{bill["title"]}" : bill["label"]
      data["og_title"] = bill["title"] || bill["label"]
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

  class Generator < Jekyll::Generator
    safe true
    priority :highest

    def generate(site)
      dir = File.expand_path(site.config.fetch("yan_data", "../data/out"), site.source)
      read = ->(path) { JSON.parse(File.read(File.join(dir, path))) }
      read_optional = ->(path) { File.exist?(File.join(dir, path)) ? read.call(path) : nil }

      meta = read.call("meta.json")
      members = read.call("members.json")["members"]
      votes = read.call("votes.json")["votes"]

      members.each do |m|
        MEMBER_LINKS.each { |key| m[key] = Yan.web_url(m[key]) if m.key?(key) }
        m["url"] = Yan.member_url(m["bioguide_id"])
        m["name"] = Yan.member_name(m)
        m["seat"] = Yan.seat(m)
        m["party_name"] = PARTY_NAMES[m["party"]]
        m["caucus_name"] = CAUCUS_NAMES.fetch(m["caucus_party"], m["caucus_party"])
        m["state_name"] = STATE_NAMES.fetch(m["state"], m["state"])
        m["initials"] = Yan.initials(m)
        m["chamber_name"] = m["chamber"] == "senate" ? "U.S. Senate" : "U.S. House"
        m["where"] = Yan.where(m)
        m["service_line"] = Yan.service_line(m)
        m["accounts"] = Yan.accounts(m)
        m["website_label"] = Yan.website_label(m["website_url"])
        # Exports before per-Congress stats had neither field: their stats are meta's Congress.
        m["last_congress"] ||= meta["congress"]
        m["earlier_congresses"] = (m["congresses"] || []).select do |c|
          c["congress"].to_i != m["last_congress"].to_i && c["roll_calls"]
        end
      end
      medians = Yan.chamber_medians(members, meta["congress"])
      Yan.median_members(members, meta["congress"]).each_value { |ms| ms.each { |m| m["in_median"] = true } }
      members.each { |m| m["median"] = medians[m["chamber"]] if m["last_congress"].to_i == meta["congress"].to_i }
      members.sort_by! { |m| [m["last_name"].to_s, m["first_name"].to_s, m["bioguide_id"]] }
      by_id = members.to_h { |m| [m["bioguide_id"], m] }

      positions_by_member = Hash.new { |h, k| h[k] = [] }
      views = {}
      vote_pages = {}
      measure_areas = Yan.measure_areas(votes)
      # Slugs of the areas that get a page (Yan.policy_areas), for member pages' links.
      area_slugs = measure_areas.values.map { |area, _| Yan.area_slug(area) }.uniq
      votes.each do |v|
        v["url"] = Yan.vote_url(v)
        v["source_url"] = Yan.web_url(v["source_url"])
        v["congress_gov_url"] = Yan.web_url(v["congress_gov_url"])
        v["congress_gov_text_url"] = Yan.text_url(v["congress_gov_url"])
        v["chamber_name"] = CHAMBER_NAMES[v["chamber"]]
        v["bill_url"] = Yan.bill_url(v)
        v["procedure"] = Yan.procedure(v, site.data["procedures"] || {})
        # What /votes/ filters by (the groupings of the /activity/ charts).
        v["kind"] = Yan.vote_kind(v.dig("procedure", "key"))
        v["area_row"] = Yan.policy_row(v)
        v["caucus_sides"] = Yan.caucus_sides(v)
        # Its measure's policy area and that area's page (Yan.measure_areas), when it has one.
        if (area = measure_areas.dig(Yan.measure_key(v), 0))
          v["policy_area_page"] = { "area" => area, "url" => Yan.policy_area_url(area) }
        end
        doc = read.call("votes/#{v["vote_id"]}.json")
        as_of = Yan.members_as_of(doc, by_id)
        v["result_label"] = Yan.result_label(v, as_of)
        view = Yan.vote_view(v, doc, as_of, by_id)
        # The vote page map's shapes (scripts/build_vote_map.py); the table shows either way.
        # A file without members_as_of_vote has only latest districts, so just meta's Congress gets a map.
        map_src = "/assets/maps/#{v["congress"].to_i}.json"
        seats_known = doc.key?("members_as_of_vote") || v["congress"].to_i == meta["congress"].to_i
        if view["state_map"] && seats_known && File.exist?(File.join(site.source, map_src))
          view["state_map"]["src"] = map_src
        end
        views[v["vote_id"]] = view

        against_ids = doc["against_party_majority"].to_h { |a| [a["bioguide_id"], true] }
        rows = doc["positions"].map do |id, raw|
          m = as_of[id] || {}
          kind = Yan.position_kind(raw)
          positions_by_member[id] << { "vote" => v, "position" => raw, "against" => against_ids.key?(id),
                                       "caucus" => m["caucus_party"],
                                       "majority" => (mp = doc["caucus_majority_position"][m["caucus_party"]]) && view["words"][mp] }
          { "id" => id, "name" => m["name"], "sort" => [m["last_name"].to_s, m["first_name"].to_s],
            "party" => m["party"], "state" => m["state"], "seat" => m["seat"],
            "position" => raw, "mark" => MARKS[kind] }
        end
        rows.sort_by! { |r| r["sort"] }
        rows.each { |r| r.delete("sort") }
        site.pages << (vote_pages[v["vote_id"]] = VotePage.new(site, view, rows))
      end
      # Each vote's view is built in the loop above, so the measure tables come after it.
      Yan.measure_votes(votes, views).each { |id, group| vote_pages[id].data["measure_votes"] = group }
      votes.select { |v| v["bill_url"] }.group_by { |v| v["bill_url"] }.each_value do |list|
        site.pages << BillPage.new(site, Yan.bill_page(list, views))
      end
      resolutions = Yan.member_resolutions(site.data["member_resolutions"], votes, views)

      # Absent until the pipeline first exports it: then /committees/ says so and no committee pages are built.
      committees = Yan.committees_view((read_optional.call("committees.json") || {})["committees"], by_id)
      committees.each { |c| site.pages << CommitteePage.new(site, c) }
      committees_by_id = committees.to_h { |c| [c["committee_id"], c] }
      site.data["committees"] = committees

      votes_by_id = votes.to_h { |v| [v["vote_id"], v] }
      # Absent until the pipeline first exports it.
      site.data["record_corrections"] = Yan.record_corrections((read_optional.call("corrections.json") || {})["corrections"], votes_by_id)
      # Absent until the pipeline first exports it.
      site.data["senate_actions"] = Yan.senate_actions((read_optional.call("senate_floor_actions.json") || {})["actions"],
                                                       votes_by_id)
      site.data["voice_confirmations"] = Yan.voice_confirmations(
        (read_optional.call("senate_voice_confirmations.json") || {})["days"])
      # Absent until the pipeline first exports it.
      laws_doc = read_optional.call("laws_and_vetoes.json") || {}
      site.data["laws"] = Yan.laws_and_vetoes(laws_doc["outcomes"], votes_by_id)
      # site.time is Eastern (timezone in _config.yml).
      site.data["awaiting_president"] = Yan.awaiting_president(laws_doc["awaiting"], votes_by_id, site.time)
      # Absent until the pipeline first exports it; /bills/ then says the counts aren't available yet.
      site.data["bill_funnel"] = Yan.bill_funnel(read_optional.call("bill_funnel.json"))
      # Absent until the pipeline first exports it, and empty until the bill status data has
      # policy areas; /policy-areas/ leaves its section out until a Congress is listed.
      site.data["policy_area_introduced"] = (read_optional.call("policy_area_introduced.json") || {})["congresses"] || []
      chamber_months = Yan.chamber_months(votes)
      map_file = File.join(site.source, "_maps", "#{meta["congress"]}.json")
      district_map = File.exist?(map_file) && JSON.parse(File.read(map_file))
      map_index = Yan.member_map_index(district_map)

      # Newest first already (votes.json order), so each member's list is too.
      members.each do |m|
        list = positions_by_member[m["bioguide_id"]]
        next if list.empty?

        bills = read_optional.call("members/#{m["bioguide_id"]}.json") || {}
        # The last Congress's list is nil until first fetched; the page leaves it out, and
        # shows only earlier Congresses' lists, if any.
        lists = %w[sponsored cosponsored].each_with_object({}) do |kind, h|
          h[kind] = Yan.congress_bills(bills[kind], m["last_congress"])
          h["#{kind}_earlier"] = Yan.earlier_congress_bills(bills[kind], m["last_congress"])
        end
        [*lists["sponsored"], *lists["cosponsored"],
         *(lists["sponsored_earlier"] + lists["cosponsored_earlier"]).flat_map { |g| g["bills"] }].each do |b|
          b["congress_gov_url"] = Yan.web_url(b["congress_gov_url"])
          vote = b["latest_vote_id"] && votes_by_id[b["latest_vote_id"]]
          b["vote_url"] = vote && vote["url"]
        end
        # Who introduced each cosponsored bill (nil until known, or for a member not on the site).
        [*lists["cosponsored"], *lists["cosponsored_earlier"].flat_map { |g| g["bills"] }].each do |b|
          s = by_id[b["sponsor_bioguide_id"]]
          b["sponsor"] = s && { "name" => s["name"], "url" => s["url"], "bioguide_id" => s["bioguide_id"],
                                "initials" => s["initials"] }
        end
        lists["sponsored_areas"] = Yan.member_areas(lists["sponsored"])
        lists["cosponsored_areas"] = Yan.member_areas(lists["cosponsored"])
        lists["bio"] = Yan.member_bio(bills["bio"])
        lists["committees"] = Yan.member_committees(bills["committees"], committees_by_id)
        lists["resolutions"] = resolutions.fetch(m["bioguide_id"], [])
        # Current members only, and they hold seats in meta's Congress, whose map this is.
        lists["map"] = Yan.member_map(m, map_index)
        lists["map"]["congress"] = meta["congress"] if lists["map"]
        congress = m["last_congress"].to_i
        this_congress = list.select { |p| p["vote"]["congress"].to_i == congress }
        months = Yan.member_chamber_months(this_congress, chamber_months, congress)
        lists["months"] = Yan.member_months(this_congress, months)
        lists["majority_months"] = Yan.member_majority_months(this_congress, months)
        lists["majority_basis"] = Yan.majority_basis(m, this_congress)
        lists["vote_areas"] = Yan.member_vote_areas(bills["votes_by_area"], congress, area_slugs)
        lists["agreement"] = Yan.member_agreement(bills["agreement"], congress, by_id)
        lists["activity"] = Yan.member_activity(
          list, [*lists["sponsored"], *lists["sponsored_earlier"].flat_map { |g| g["bills"] }],
          [*lists["cosponsored"], *lists["cosponsored_earlier"].flat_map { |g| g["bills"] }]
        )
        lists["activity_shown"] = Yan::ACTIVITY_SHOWN
        m["has_page"] = true
        site.pages << MemberPage.new(site, m, lists)
      end

      # Absent until the pipeline first ingests the floor schedules.
      schedule = read_optional.call("floor_schedule.json") || { "items" => [] }
      schedule["items"].each { |item| item["congress_gov_url"] = Yan.web_url(item["congress_gov_url"]) }
      site.data["schedule"] = Yan.schedule_view(schedule, votes_by_id, site.time)
      site.data["live_floor"] = Yan.live_floor(schedule["floor_status"])
      # For the notes written from floor data (_plugins/notes.rb).
      site.data["floor_status"] = schedule["floor_status"]
      # Absent until the pipeline first logs session days.
      site.data["meetings"] = Yan.meeting_lines(read_optional.call("session_days.json"), schedule["floor_status"], site.time)
      # site.time is Eastern (timezone in _config.yml), the floor's own clock.
      site.data["schedule_calendar"] = Yan.schedule_calendar(site.data["schedule"], votes, site.time,
                                                             schedule["senate_next_convene_et"])

      # Absent until the pipeline first exports it.
      site.data["closed_meetings"] = Yan.closed_meetings((read_optional.call("closed_meetings.json") || {})["meetings"],
                                                         committees_by_id, site.time)
      # Absent until the pipeline first exports it. Each committee page shows its own (the
      # pages share the committee hashes, so this reaches them).
      # open_meetings.json is listed with them; absent until the pipeline first exports it.
      hearings = Yan.hearings((read_optional.call("hearings.json") || {})["hearings"], committees_by_id, site.time,
                              (read_optional.call("open_meetings.json") || {})["meetings"])
      site.data["hearings"] = hearings
      committees.each { |c| c["hearings"] = hearings["by_committee"][c["committee_id"]] }
      # Absent until the pipeline first exports it.
      site.data["court"] = Yan.court_arguments(
        (read_optional.call("supreme_court_arguments.json") || {})["arguments"], site.time
      )

      site.data["meta"] = meta
      site.data["dictionary"] = Yan.dictionary(site.data["procedures"] || {})
      site.data["dictionary"].each { |e| site.pages << DictionaryTermPage.new(site, e) }
      site.data["members"] = members
      site.data["report_cards"] = Yan.report_cards(members, meta["congress"])
      # Member pages render after this, so each listed member's page gets its row.
      site.data["report_cards"].each_value do |card|
        card["rows"].each { |row| row["member"]["report_card"] = Yan.member_report_card(card, row) }
      end
      site.data["report_cards_measures"] = Yan::REPORT_CARD_MEASURES
      site.data["district_map"] = Yan.district_map(district_map, members)
      # The map's ZIP code lookup (scripts/build_zip_lookup.py), fetched by the browser on a search.
      zip_file = "/assets/maps/zip-#{meta["congress"]}.json"
      site.data["zip_lookup"] = zip_file if File.exist?(File.join(site.source, zip_file))
      site.data["votes"] = votes
      site.data["vote_kinds"] = Yan::VOTE_KINDS.map { |k| k.slice("key", "label") }
      site.data["vote_volume"] = Yan.vote_volume(votes)
      site.data["policy_volume"] = Yan.policy_volume(votes)
      site.data["party_majorities"] = Yan.party_majorities(votes)
      # Absent until the pipeline first exports it; /trends/ then says the counts aren't available yet.
      site.data["trends"] = Yan.trends((read_optional.call("trends.json") || {})["months"])
      site.data["policy_areas"] = Yan.policy_areas(measure_areas)
      site.data["policy_areas"].each { |a| site.pages << PolicyAreaPage.new(site, a) }
      areas_by_slug = site.data["policy_areas"].to_h { |a| [a["slug"], a] }
      votes.each do |v|
        related = Yan.related_measures(v, areas_by_slug)
        vote_pages[v["vote_id"]].data["related_measures"] = related if related
      end
      # Each area's page, by name, for the /activity/ table and the home page's list:
      # only names a page is under, so every link has a page.
      site.data["policy_area_urls"] = site.data["policy_areas"].to_h { |a| [a["area"], a["url"]] }
      site.pages << ActivityVotesFile.new(site, Yan.activity_votes(votes))
      site.data["leads"] = {
        "all" => views[votes.first["vote_id"]],
        "house" => (v = votes.find { |x| x["chamber"] == "house" }) && views[v["vote_id"]],
        "senate" => (v = votes.find { |x| x["chamber"] == "senate" }) && views[v["vote_id"]]
      }
      site.data["home"] = {
        "week" => Yan.home_week(site.data["vote_volume"]),
        "closest" => Yan.closest_votes(votes, views),
        "against" => Yan.against_votes(votes, views),
        "leaders" => Yan.chamber_leaders(members)
      }
      shown_items = site.data["schedule"]["house_weeks"].flat_map { |w| w["groups"].flat_map { |g| g["items"] } }
      site.data["quiet"] = Yan.quiet_since(shown_items, votes, site.time)
      site.data["board"] = { "breakdowns" => Yan.board_breakdowns(votes, views, site.time), "updated" => Yan.updated_label(site.time),
                             "today" => Yan.board_today(shown_items, votes, site.data["live_floor"], site.time,
                                                                       site.data["senate_actions"]["days"]),
                             "hearings" => Yan.board_hearings(site.data["hearings"]["week"]),
                             "court" => Yan.board_court(site.data["court"], site.time) }
    end
  end

  module Filters
    AP_MONTHS = %w[Jan. Feb. March April May June July Aug. Sept. Oct. Nov. Dec.].freeze

    # AP style date: "Nov. 10, 2026".
    def ap_date(input)
      d = input.is_a?(String) ? Date.parse(input) : input.to_date
      "#{AP_MONTHS[d.month - 1]} #{d.day}, #{d.year}"
    end

    def self.ap_date(input) = Object.new.extend(self).ap_date(input)

    # 4 -> "4th"
    def self.ordinal(n) = Object.new.extend(self).ordinal(n)

    # 280000 -> "280,000"
    def with_commas(n) = Yan.with_commas(n.to_i)

    def ordinal(n)
      n = n.to_i
      suffix = (11..13).cover?(n % 100) ? "th" : { 1 => "st", 2 => "nd", 3 => "rd" }.fetch(n % 10, "th")
      "#{n}#{suffix}"
    end
  end
end

Liquid::Template.register_filter(Yan::Filters)
