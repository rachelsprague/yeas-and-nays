# Part of _plugins/yan_data.rb (which loads every part): kinds of vote (procedures.yml) and the dictionary of floor terms.

module Yan
  # The plain-language definition for a vote's question, from _data/procedures.yml.
  # Measure-type notes ("Bills become law if…") go with passage votes.
  def self.procedure(v, procedures)
    q = (procedures["questions"] || []).find do |p|
      Regexp.new(p["match"], Regexp::IGNORECASE).match?(v["question"].to_s) &&
        (p["title"].nil? || Regexp.new(p["title"], Regexp::IGNORECASE).match?(v["measure_title"].to_s))
    end
    return nil unless q

    note = (procedures["measures"] || []).find { |m| m["types"].include?(v["bill_type"]) }
    lead, rest = definition_lead(q["definition"], q["lead"] || 1)
    { "key" => q["key"], "term" => q["term"], "definition" => q["definition"], "more" => q["more"],
      "lead" => lead, "rest" => rest,
      "measure_note" => (%w[passage suspend].include?(q["key"]) && note) ? note["definition"] : nil,
      "measure_term" => (%w[passage suspend].include?(q["key"]) && note) ? note["term"] : nil }
  end

  # A definition's first sentences (one, or the entry's `lead` count when the
  # first alone doesn't say what the vote decides) and the rest (nil when
  # nothing is left), so a vote page shows the lead and puts the rest in a
  # <details> above the tally. A sentence ends at a period after a lowercase
  # letter, a quote or a parenthesis, then a space and a capital, so "U.S. House"
  # and "H.R. 1" stay whole.
  def self.definition_lead(definition, sentences = 1)
    parts = definition.to_s.strip.split(/(?<=[a-z")]\.)\s+(?=[A-Z])/)
    rest = parts.drop(sentences).join(" ")
    [parts.take(sentences).join(" "), rest.empty? ? nil : rest]
  end

  # The explainers about the vote's kind of measure, from procedures.yml's
  # `topics`: each whose `title` pattern matches the measure title, as
  # { "key", "url", "label" }. They go with any question, so a motion to
  # discharge a war powers resolution keeps its own definition and links both.
  def self.topics(v, procedures)
    (procedures["topics"] || [])
      .select { |t| Regexp.new(t["title"], Regexp::IGNORECASE).match?(v["measure_title"].to_s) }
      .map { |t| { "key" => t["key"], "url" => t.dig("more", "url"), "label" => t.dig("more", "label") } }
  end

  # Each topic's measures with a page on this site, for its explainer:
  # { key => [{ "label", "title", "url", "votes" }] }, the measure with the
  # newest roll call first and each measure's roll calls newest first. Reads
  # each vote's "topics" and "bill_url", so it runs after the vote pages are
  # built. Every topic has a list, empty when no vote matches.
  def self.topic_measures(votes, procedures)
    (procedures["topics"] || []).to_h do |t|
      matched = votes.select { |v| v["bill_url"] && (v["topics"] || []).any? { |x| x["key"] == t["key"] } }
      measures = matched.group_by { |v| v["bill_url"] }.map do |url, list|
        list = list.sort_by { |v| vote_order(v) }.reverse
        { "label" => list.first["measure_label"], "title" => list.first["measure_title"], "url" => url, "votes" => list }
      end
      [t["key"], measures.sort_by { |m| vote_order(m["votes"].first) }.reverse]
    end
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
end
