# Part of _plugins/yan_data.rb (which loads every part): Supreme Court oral arguments.

module Yan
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
end
