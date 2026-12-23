# Part of _plugins/yan_data.rb (which loads every part): committee hearings, markups and closed meetings.

module Yan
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
end
