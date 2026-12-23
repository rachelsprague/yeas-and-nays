# Part of _plugins/yan_data.rb (which loads every part): floor schedules, session days, the calendar and the board's Today screen.

module Yan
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
end
