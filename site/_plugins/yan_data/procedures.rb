# Part of _plugins/yan_data.rb (which loads every part): kinds of vote (procedures.yml) and the dictionary of floor terms.

require "cgi"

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
    measure_note = (%w[passage suspend].include?(q["key"]) && note) ? note["definition"] : nil
    lead_html, rest_html, measure_note_html = gloss([lead, rest, measure_note], glossary(procedures), q["key"])
    { "key" => q["key"], "term" => q["term"], "definition" => q["definition"], "more" => q["more"],
      "lead" => lead, "rest" => rest,
      "measure_note" => measure_note,
      "measure_term" => measure_note ? note["term"] : nil,
      "lead_html" => lead_html, "rest_html" => rest_html, "measure_note_html" => measure_note_html }
  end

  # The dictionary entries a vote page marks where its definition uses them:
  # each entry in procedures.yml with a `gloss` pattern (matched ignoring
  # case), as { "key", "term", "pattern", "lead", "url" }. Only entries with a
  # pattern, so a word like "present" or "rule" in its everyday sense is never
  # marked; the pattern names the floor-term use.
  def self.glossary(procedures)
    %w[questions measures terms].flat_map { |list| procedures[list] || [] }.select { |e| e["gloss"] }.map do |e|
      { "key" => e["key"], "term" => e["term"], "pattern" => Regexp.new(e["gloss"], Regexp::IGNORECASE),
        "lead" => definition_lead(e["definition"], e["lead"] || 1).first, "url" => "/how/dictionary/#{e['key']}/" }
    end
  end

  # The texts (nil stays nil) as HTML, with the first use of each glossary
  # term across all of them marked (gloss_mark), never the vote's own kind
  # (skip_key). Where two terms' matches overlap, the earlier one wins.
  def self.gloss(texts, glossary, skip_key)
    pending = glossary.reject { |g| g["key"] == skip_key }
    texts.map do |text|
      next nil if text.nil?

      html = +""
      pos = 0
      loop do
        hits = pending.filter_map do |g|
          m = g["pattern"].match(text, pos)
          [m, g] if m && !m[0].empty?
        end
        break if hits.empty?

        m, g = hits.min_by { |hm, _| hm.begin(0) }
        html << CGI.escapeHTML(text[pos...m.begin(0)]) << gloss_mark(m[0], g)
        pos = m.end(0)
        pending.delete(g)
      end
      html << CGI.escapeHTML(text[pos..])
    end
  end

  # One marked term: a link to its dictionary page, and a button that opens
  # the definition's first sentence in a popover (HTML popover attribute, no
  # script). site.css shows the button where the browser supports popovers
  # and the link elsewhere, so either way the term leads to its definition,
  # by tap or keyboard, never by hover alone. Each key is marked once per
  # definition; a page that shows a vote's definition more than once (the
  # home page's lead) prefixes the ids per copy (procedure.html, gloss_id).
  def self.gloss_mark(text, g)
    t = CGI.escapeHTML(text)
    id = "gloss-#{g['key']}"
    %(<a class="gloss gloss-link" href="#{g['url']}" data-pagefind-ignore>#{t}</a>) +
      %(<button type="button" class="gloss gloss-btn" popovertarget="#{id}">#{t}</button>) +
      %(<span class="gloss-pop" id="#{id}" popover data-pagefind-ignore>) +
      %(<strong>#{CGI.escapeHTML(g['term'])}:</strong> #{CGI.escapeHTML(g['lead'])} ) +
      %(<a href="#{g['url']}">Dictionary entry</a>) +
      %(<button type="button" class="gloss-close" popovertarget="#{id}" popovertargetaction="hide" aria-label="Close">×</button></span>)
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
