# Part of _plugins/yan_data.rb (which loads every part): laws, vetoes and measures awaiting the President.

module Yan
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
end
