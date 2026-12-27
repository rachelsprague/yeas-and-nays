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
    { "key" => q["key"], "term" => q["term"], "definition" => q["definition"], "more" => q["more"],
      "measure_note" => (%w[passage suspend].include?(q["key"]) && note) ? note["definition"] : nil,
      "measure_term" => (%w[passage suspend].include?(q["key"]) && note) ? note["term"] : nil }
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
