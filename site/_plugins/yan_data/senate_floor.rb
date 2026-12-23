# Part of _plugins/yan_data.rb (which loads every part): Senate floor actions without a roll call and voice-vote confirmations.

module Yan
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
end
