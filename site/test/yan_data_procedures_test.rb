# Tests for _plugins/yan_data.rb: procedures. Run all with `make sitetest`.

require_relative "yan_data_helper"

class ProcedureTest < Minitest::Test
  def key(question, measure_title: nil, bill_type: nil)
    Yan.procedure({ "question" => question, "measure_title" => measure_title, "bill_type" => bill_type },
                  PROCEDURES)&.fetch("key")
  end

  def test_rule_needs_a_consideration_title
    assert_equal "rule", key("On Agreeing to the Resolution",
                             measure_title: "Providing for consideration of the bill (H.R. 1)")
    assert_equal "passage", key("On Agreeing to the Resolution", measure_title: "Expressing support for X")
  end

  # The question reads only "On Agreeing to the Resolution", so the title tells
  # an expulsion apart; a motion to table one is still a motion to table.
  def test_expulsion_needs_an_expulsion_title
    assert_equal "expel", key("On Agreeing to the Resolution",
                              measure_title: "Providing for the expulsion of Representative X from the House")
    assert_equal "expel", key("On the Resolution", measure_title: "Expelling Senator X")
    assert_equal "table", key("On Motion to Table", measure_title: "Expelling Representative X")
    more = Yan.procedure({ "question" => "On Agreeing to the Resolution", "measure_title" => "Expelling X" },
                         PROCEDURES)["more"]
    assert_equal({ "url" => "/how/expulsion/", "label" => "How expulsion works" }, more)
    assert_nil Yan.procedure({ "question" => "On Passage" }, PROCEDURES)["more"]
  end

  # Likewise a censure: only the vote on the resolution itself is a censure
  # vote; a motion to table or refer one keeps its own definition.
  def test_censure_needs_a_censure_title
    assert_equal "censure", key("On Agreeing to the Resolution",
                                measure_title: "Censuring Representative X of Y")
    assert_equal "censure", key("On the Resolution", measure_title: "Censuring and condemning Senator X")
    assert_equal "table", key("On Motion to Table", measure_title: "Censuring Representative X")
    assert_equal "refer", key("On Motion to Refer", measure_title: "Censuring Representative X")
    assert_equal "passage", key("On Agreeing to the Resolution", measure_title: "Expressing support for censure reform")
    more = Yan.procedure({ "question" => "On Agreeing to the Resolution", "measure_title" => "Censuring X" },
                         PROCEDURES)["more"]
    assert_equal({ "url" => "/how/censure/", "label" => "How censure works" }, more)
  end

  # A Speaker election, on any ballot, links the leadership explainer.
  def test_a_speaker_election_links_the_leaders_explainer
    more = Yan.procedure({ "question" => "Election of the Speaker" }, PROCEDURES)["more"]
    assert_equal({ "url" => "/how/leaders/", "label" => "How congressional leaders are chosen" }, more)
  end

  # Concur votes, in either chamber's wording, link the amendments explainer.
  def test_concur_votes_link_the_amendments_explainer
    link = { "url" => "/how/amendments-between-chambers/", "label" => "Amendments between the House and Senate" }
    ["On Motion to Concur in the Senate Amendment",
     "On the Motion (Motion to Concur in the House Amendment to S. 1)",
     "On Motion to Concur in the Senate Amendment with an Amendment"].each do |q|
      assert_equal link, Yan.procedure({ "question" => q }, PROCEDURES)["more"], q
    end
  end

  # Override votes, in either chamber's wording, link the veto explainer.
  def test_veto_override_votes_link_the_vetoes_explainer
    link = { "url" => "/how/vetoes/", "label" => "How vetoes work" }
    ["Passage, Objections of the President To The Contrary Notwithstanding",
     "On Overriding the Veto H.R. 185"].each do |q|
      assert_equal link, Yan.procedure({ "question" => q }, PROCEDURES)["more"], q
    end
  end

  def test_specific_patterns_win_over_general_ones
    assert_equal "concur_amendment", key("On Motion to Concur in the Senate Amendment with an Amendment")
    assert_equal "concur", key("On Motion to Concur in the Senate Amendment")
    assert_equal "suspend", key("On Motion to Suspend the Rules and Pass, as Amended")
    assert_equal "table", key("On Motion to Table the Motion to Reconsider")
    assert_equal "cloture", key("On the Cloture Motion")
  end

  def test_matching_ignores_case
    assert_equal "previous_question", key("ON ORDERING THE PREVIOUS QUESTION")
  end

  def test_veto_override_questions_in_both_chambers
    assert_equal "veto_override", key("Passage, Objections of the President To The Contrary Notwithstanding")
    assert_equal "veto_override", key("On Overriding the Veto")
    assert_equal "veto_override", key("On the Veto Message")
  end

  def test_quorum_calls
    assert_equal "quorum", key("Call of the House")
    assert_equal "quorum_states", key("Call by States")
  end

  def test_retaining_divisions
    assert_equal "retain_division", key("On Retaining Division A")
    assert_equal "retain_division", key("On Retaining Divisions B and C")
  end

  def test_unknown_question_has_no_definition
    assert_nil key("On Something New")
    assert_nil key(nil)
  end

  def test_measure_note_only_on_passage_votes
    passage = Yan.procedure({ "question" => "On Passage", "bill_type" => "hr" }, PROCEDURES)
    assert_match(/\ABills become law/, passage["measure_note"])
    assert_equal "Bill", passage["measure_term"]

    suspend = Yan.procedure({ "question" => "On Motion to Suspend the Rules and Pass", "bill_type" => "hres" },
                            PROCEDURES)
    assert_match(/\ASimple resolutions/, suspend["measure_note"])

    assert_nil Yan.procedure({ "question" => "On Motion to Recommit", "bill_type" => "hr" },
                             PROCEDURES)["measure_note"]
    assert_nil Yan.procedure({ "question" => "On the Nomination", "bill_type" => nil }, PROCEDURES)["measure_note"]
    assert_nil Yan.procedure({ "question" => "On Motion to Recommit", "bill_type" => "hr" },
                             PROCEDURES)["measure_term"]
  end

  # Vote pages show the first sentence above the tally and the rest in a <details>.
  def test_definition_lead_splits_after_the_first_sentence
    assert_equal ["A vote on a rule.", "Each still needs its own vote."],
                 Yan.definition_lead("A vote on a rule. Each still needs its own vote.")
    assert_equal ["One sentence only.", nil], Yan.definition_lead("One sentence only.")
    assert_equal ["Passed by the U.S. House and the Senate (see H.R. 1).", "Then it goes on."],
                 Yan.definition_lead("Passed by the U.S. House and the Senate (see H.R. 1). Then it goes on.")
  end

  def test_a_lead_count_shows_more_sentences
    assert_equal ["One. Two.", "Three."], Yan.definition_lead("One. Two. Three.", 2)
    assert_equal ["One. Two.", nil], Yan.definition_lead("One. Two.", 2)
  end

  # Each lead ends a sentence (not at an abbreviation such as "Sen." or "No."),
  # and fits the space above the tally.
  def test_every_question_definition_has_a_lead_sentence
    PROCEDURES["questions"].each do |q|
      lead, = Yan.definition_lead(q["definition"], q["lead"] || 1)
      assert_match(/[.:?]\z/, lead, q["key"])
      refute_match(/\b(Sen|Rep|Reps|No|Nos|Mr|Mrs|Ms|Dr|St|vs|Jr|Sr|Gen|Sec|Art|Cl)\.\z/, lead,
                   "#{q['key']}: the lead ends at an abbreviation, not a sentence")
      assert_operator lead.length, :<=, 320, "#{q['key']}: the lead is long for the space above the tally"
    end
  end

  # The vote page shows the threshold or decision for these kinds of vote
  # above the tally, not behind "More" (procedures.yml `lead: 2`).
  def test_leads_say_what_the_vote_decides
    leads = PROCEDURES["questions"].to_h { |q| [q["key"], Yan.definition_lead(q["definition"], q["lead"] || 1).first] }
    assert_includes leads.fetch("suspend"), "two-thirds"
    assert_includes leads.fetch("speaker"), "majority of the votes cast"
    assert_includes leads.fetch("point_of_order"), "upheld"
    assert_includes leads.fetch("retain_division"), "votes separately"
    assert_includes leads.fetch("quorum_states"), "quorum"
  end

  # procedure.html: the lead, then the rest and any measure note behind
  # "More", and no "More" when there is nothing left to show.
  def test_procedure_include_puts_the_rest_behind_more
    render = lambda do |vote|
      Liquid::Template.parse(File.read(File.expand_path("../_includes/procedure.html", __dir__)))
                      .render("include" => { "vote" => vote })
    end
    long = { "procedure" => { "key" => "x", "term" => "X", "lead" => "First.", "rest" => "Second.",
                              "lead_html" => "First.", "rest_html" => "Second." } }
    html = render.call(long)
    assert_includes html, "<p>First.</p>"
    assert_match(%r{<details class="procedure-more">.*<p>Second\.</p>.*</details>}m, html)
    assert_includes html, %(<div class="procedure-links">)
    short = { "procedure" => { "key" => "x", "term" => "X", "lead" => "Only.", "lead_html" => "Only." } }
    refute_includes render.call(short), "<details"
    note = { "procedure" => { "key" => "x", "term" => "X", "lead" => "Only.", "lead_html" => "Only.",
                              "measure_term" => "Bills", "measure_note" => "Note.", "measure_note_html" => "Note." } }
    assert_match(%r{<details class="procedure-more">.*Note\..*</details>}m, render.call(note))
  end

  # The home page shows its lead vote once per chamber tab (lead.html), so
  # each copy's popovers get their own ids; a vote page keeps the plain ones.
  def test_procedure_include_prefixes_popover_ids_per_copy
    template = Liquid::Template.parse(File.read(File.expand_path("../_includes/procedure.html", __dir__)))
    v = { "question" => "On Agreeing to the Resolution", "measure_title" => "Censuring X" }
    v["procedure"] = Yan.procedure(v, PROCEDURES)
    plain = template.render("include" => { "vote" => v })
    assert_includes plain, %(id="gloss-table")
    assert_includes plain, %(popovertarget="gloss-table">)
    copies = %w[all senate].map { |k| template.render("include" => { "vote" => v, "gloss_id" => k }) }
    assert_includes copies[0], %(id="gloss-all-table")
    assert_includes copies[0], %(popovertarget="gloss-all-table">)
    assert_includes copies[1], %(id="gloss-senate-table")
    ids = copies.join.scan(/ id="([^"]+)"/).flatten
    assert_equal ids.uniq, ids
    assert_includes copies[0], %(class="gloss-pop")
  end

  GLOSSARY = [
    { "key" => "table", "term" => "Motion to table", "pattern" => /\bmotion to table\b/i, "lead" => "Sets it aside.",
      "url" => "/how/dictionary/table/" },
    { "key" => "amendment", "term" => "Amendment", "pattern" => /(?<!constitutional )\bamendments?\b/i,
      "lead" => "A change.", "url" => "/how/dictionary/amendment/" }
  ].freeze

  # Each term is marked once, at its first use across the texts, as a link and
  # a popover button; the rest is escaped; nil stays nil.
  def test_gloss_marks_the_first_use_only
    lead, rest, none = Yan.gloss(["Amendments & a motion to table.", "Another amendment.", nil], GLOSSARY, "x")
    assert_nil none
    assert_includes lead, %(<a class="gloss gloss-link" href="/how/dictionary/amendment/" data-pagefind-ignore>Amendments</a>)
    assert_includes lead, %(<button type="button" class="gloss gloss-btn" popovertarget="gloss-amendment">Amendments</button>)
    assert_includes lead, %(<span class="gloss-pop" id="gloss-amendment" popover data-pagefind-ignore><strong>Amendment:</strong> A change. <a href="/how/dictionary/amendment/">Dictionary entry</a>)
    assert_includes lead, " &amp; a "
    assert_includes lead, %(popovertarget="gloss-table">motion to table</button>)
    assert_equal "Another amendment.", rest
  end

  def test_gloss_skips_the_votes_own_kind_and_everyday_senses
    assert_equal ["A motion to table."], Yan.gloss(["A motion to table."], GLOSSARY, "table")
    assert_equal ["A constitutional amendment."], Yan.gloss(["A constitutional amendment."], GLOSSARY, "x")
    assert_equal ["Say &quot;no&quot;."], Yan.gloss(['Say "no".'], [], "x")
  end

  # With the real procedures.yml: a censure vote's definition marks "motion to
  # table"; a cloture vote marks "nominations" but not cloture itself; a
  # joint resolution's note leaves "constitutional amendment" alone.
  def test_procedure_marks_other_terms_in_its_definition
    censure = Yan.procedure({ "question" => "On Agreeing to the Resolution", "measure_title" => "Censuring X" }, PROCEDURES)
    assert_includes censure["rest_html"], %(popovertarget="gloss-table">motion to table</button>)
    assert_equal censure["lead"], censure["lead_html"]
    cloture = Yan.procedure({ "question" => "On the Cloture Motion" }, PROCEDURES)
    html = [cloture["lead_html"], cloture["rest_html"]].join(" ")
    assert_includes html, %(popovertarget="gloss-nomination">nominations</button>)
    refute_includes html, "gloss-cloture"
    hjres = Yan.procedure({ "question" => "On Passage", "bill_type" => "hjres" }, PROCEDURES)
    refute_includes hjres["measure_note_html"], "gloss-amendment"
  end

  # Each gloss pattern compiles and finds its own term, so a typo never
  # silently marks nothing.
  def test_every_gloss_pattern_matches_its_term
    Yan.glossary(PROCEDURES).each do |g|
      words = g["term"].sub(/\s*\(.*\)\z/, "")
      words = "usually a rule" if g["key"] == "rule"
      assert_match g["pattern"], words, g["key"]
    end
    assert_operator Yan.glossary(PROCEDURES).size, :>=, 10
  end

  def test_empty_procedures
    assert_nil Yan.procedure({ "question" => "On Passage" }, {})
  end

  # Keys are the dictionary page's anchors and its term pages' paths
  # (/how/dictionary/{key}/), so each is unique across all
  # three lists, and none is an id the page already uses; each has a term and
  # a definition, so no entry renders empty.
  def test_every_entry_has_a_unique_key
    entries = %w[questions measures terms].flat_map { |list| PROCEDURES[list] }
    assert_empty entries.reject { |e| e["term"].to_s.strip != "" && e["definition"].to_s.strip != "" }
    keys = entries.map { |e| e["key"] }
    assert_empty keys.select { |k| k.nil? || k !~ /\A[a-z][a-z_]*\z/ }
    assert_equal keys.uniq, keys
    refute_includes keys, "main"
    refute_includes keys, "terms"
  end

  def test_dictionary_sorts_every_entry_and_resolves_see_also
    entries = Yan.dictionary(PROCEDURES)
    assert_equal %w[questions measures terms].sum { |list| PROCEDURES[list].size }, entries.size
    terms = entries.map { |e| e["term"] }
    assert_equal terms.sort_by(&:downcase), terms
    filibuster = entries.find { |e| e["key"] == "filibuster" }
    assert_equal "/how/dictionary/filibuster/", filibuster["url"]
    assert_equal [{ "key" => "cloture", "term" => "Cloture (Senate)", "url" => "/how/dictionary/cloture/" }],
                 filibuster["see"]
    assert_equal({ "url" => "/how/expulsion/", "label" => "How expulsion works" },
                 entries.find { |e| e["key"] == "expel" }["more"])
    assert_equal [], entries.find { |e| e["key"] == "bill" }["see"]
  end

  WAR_POWERS = { "key" => "war_powers", "url" => "/how/war-powers/", "label" => "How war powers resolutions work" }.freeze

  # A war powers measure links its explainer whatever the question, and the
  # question keeps its own definition.
  def test_war_powers_measures_link_the_explainer_on_every_question
    [["On the Motion to Discharge S.J.Res. 98", "discharge",
      "A joint resolution to direct the removal of United States Armed Forces from hostilities within or against Venezuela that have not been authorized by Congress."],
     ["On the Point of Order S.J.Res. 124", "point_of_order",
      "A joint resolution to direct the removal of United States Armed Forces from hostilities within or against the Republic of Cuba that have not been authorized by Congress."],
     ["On Agreeing to the Resolution", "passage",
      "Directing the President, pursuant to section 5(c) of the War Powers Resolution, to remove United States Armed Forces from hostilities"],
     ["On Agreeing to the Resolution", "passage",
      "Directing the President pursuant to section 5(c) of the War Powers Resolution to remove the United States Armed Forces from Lebanon"]].each do |question, kind, title|
      v = { "question" => question, "measure_title" => title }
      assert_equal [WAR_POWERS], Yan.topics(v, PROCEDURES), title
      assert_equal kind, Yan.procedure(v, PROCEDURES)["key"], title
    end
  end

  def test_other_armed_forces_measures_have_no_topic
    ["To limit the provision of support by the Armed Forces to civilian law enforcement activities.",
     "National Defense Authorization Act for Fiscal Year 2026", nil].each do |title|
      assert_empty Yan.topics({ "question" => "On Passage", "measure_title" => title }, PROCEDURES), title.inspect
    end
    assert_empty Yan.topics({ "measure_title" => "War Powers Resolution" }, {})
  end

  def test_topic_measures_group_by_measure_newest_first
    vote = lambda do |id, date, url, topics: [WAR_POWERS]|
      { "vote_id" => id, "vote_date" => date, "bill_url" => url, "measure_label" => url.to_s.upcase,
        "measure_title" => "Title of #{url}", "topics" => topics }
    end
    votes = [vote.call("s3", "2026-03-01", "/bills/119/sjres-2/"),
             vote.call("s2", "2026-02-01", "/bills/119/sjres-1/"),
             vote.call("s1", "2026-01-01", "/bills/119/sjres-2/"),
             vote.call("s4", "2026-04-01", "/bills/119/hr-1/", topics: []),
             vote.call("s5", "2026-05-01", nil)]
    got = Yan.topic_measures(votes, PROCEDURES)["war_powers"]
    assert_equal %w[/bills/119/sjres-2/ /bills/119/sjres-1/], got.map { |m| m["url"] }
    assert_equal %w[s3 s1], got.first["votes"].map { |v| v["vote_id"] }
    assert_equal "/BILLS/119/SJRES-2/", got.first["label"]
    assert_equal({ "war_powers" => [] }, Yan.topic_measures([], PROCEDURES))
    assert_equal({}, Yan.topic_measures(votes, {}))
  end

  def test_dictionary_stops_on_an_unknown_see_also_key
    procedures = { "terms" => [{ "key" => "a", "term" => "A", "definition" => "x", "see" => ["nope"] }] }
    assert_raises(KeyError) { Yan.dictionary(procedures) }
  end
end
