# Tests for _plugins/yan_data.rb: vote pages' "Write to your members" (contacts.rb).
# Run all with `make sitetest`.

require_relative "yan_data_helper"

class ContactsTest < Minitest::Test
  include SiteBuild

  def member(id, chamber, state, district = nil, extra = {})
    { "bioguide_id" => id, "first_name" => "F#{id}", "last_name" => "L#{id}", "party" => "R", "chamber" => chamber,
      "state" => state, "district" => district, "is_current" => true, "is_voting_member" => true }.merge(extra)
  end

  def test_house_members_by_seat_and_senators_by_state
    members = [member("H1", "house", "KY", 4, "contact_form_url" => "https://ky4.house.gov/contact",
                      "website_url" => "https://ky4.house.gov", "phone" => "202-225-4706", "phone_tel" => "+12022254706"),
               member("H2", "house", "WY", 0, "website_url" => "https://wy.house.gov"),
               member("S2", "senate", "KY", nil, "last_name" => "Bee"),
               member("S1", "senate", "KY", nil, "last_name" => "Ay"),
               member("H0", "house", "KY", 4, "is_current" => false),
               member("D1", "house", "DC", 0, "is_voting_member" => false)]
    c = Yan.contacts(members, [{ "state" => "KY", "district" => 4 }, { "state" => "KY", "district" => 5 },
                               { "state" => "WY", "district" => 0 }])
    assert_equal %w[KY-4 WY], c["house"].keys
    # Every seat on the map is named, a vacant one (KY-5) too.
    assert_equal({ "house" => { "KY-4" => "Kentucky's 4th District", "KY-5" => "Kentucky's 5th District",
                                "WY" => "Wyoming's at-large district" },
                   "senate" => { "KY" => "Kentucky", "WY" => "Wyoming" } }, c["places"])
    ky4 = c["house"]["KY-4"]
    assert_equal({ "id" => "H1", "name" => "FH1 LH1", "code" => "R-KY-4", "salutation" => "Representative LH1",
                   "constituent" => "Kentucky's 4th District", "url" => "/members/H1/",
                   "contact_url" => "https://ky4.house.gov/contact", "contact_kind" => "form",
                   "phone" => "202-225-4706", "phone_tel" => "+12022254706" }, ky4)
    # No contact form on record: the official website, labeled as one.
    assert_equal ["https://wy.house.gov", "website", "Wyoming's at-large district"],
                 c["house"]["WY"].values_at("contact_url", "contact_kind", "constituent")
    # Senators in name order, addressed as senators, from their state.
    assert_equal ["Senator Ay", "Senator Bee"], c["senate"]["KY"].map { |s| s["salutation"] }
    assert_equal ["Kentucky", "R-KY"], c["senate"]["KY"].first.values_at("constituent", "code")
  end

  def test_links_must_be_http
    c = Yan.contacts([member("H1", "house", "KY", 4, "contact_form_url" => "javascript:alert(1)",
                             "website_url" => "ftp://example.gov")])
    refute c["house"]["KY-4"].key?("contact_url")
    refute c["house"]["KY-4"].key?("contact_kind")
  end

  VOTE = { "chamber" => "house", "roll_number" => 317, "congress" => 119, "session" => 2,
           "vote_date" => "2026-11-10", "question" => "On Passage", "measure_label" => "H.R. 1",
           "measure_title" => "An Act to name a post office", "result_label" => "Passed",
           "source_url" => "https://clerk.house.gov/Votes/2026317" }.freeze

  def test_letter_facts_name_the_roll_call_question_measure_and_title
    f = Yan.letter_facts(VOTE)
    assert_equal "House roll call 317 (119th Congress, session 2), held Nov. 10, 2026: " \
                 "On Passage · H.R. 1: An Act to name a post office", f["about"]
    assert_equal ["house", "House", "Passed", "https://clerk.house.gov/Votes/2026317"],
                 f.values_at("chamber", "chamber_word", "result", "source")
  end

  def test_letter_facts_skip_a_label_in_the_question_and_a_title_that_is_the_question
    f = Yan.letter_facts(VOTE.merge("chamber" => "senate", "question" => "On the Nomination PN12",
                                    "measure_label" => "PN12", "measure_title" => "A B, of C, to be D"))
    assert_equal "Senate roll call 317 (119th Congress, session 2), held Nov. 10, 2026: " \
                 "On the Nomination PN12: A B, of C, to be D", f["about"]
    speaker = Yan.letter_facts(VOTE.merge("question" => "Election of the Speaker", "measure_label" => nil,
                                          "measure_title" => nil, "vote_title" => nil))
    assert speaker["about"].end_with?("held Nov. 10, 2026: Election of the Speaker"), speaker["about"]
    refute Yan.letter_facts(VOTE.merge("source_url" => "javascript:x")).key?("source")
    # No measure title: the Senate's vote title, as the page heading shows it.
    senate = Yan.letter_facts(VOTE.merge("chamber" => "senate", "question" => "On the Motion",
                                         "measure_label" => nil, "measure_title" => " ",
                                         "vote_title" => "A motion to adjourn"))
    assert senate["about"].end_with?("held Nov. 10, 2026: On the Motion: A motion to adjourn"), senate["about"]
  end

  def test_vote_pages_carry_the_tool_and_the_site_writes_the_contacts_file
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]],
                       files: "{index.html,contacts.json}")
    html = pages["/votes/119/house/1/1/index.html"]
    assert_includes html, %(id="write-h")
    assert_includes html, %(data-contacts="/assets/data/contacts.json")
    assert_includes html, %(data-zip="/assets/maps/zip-119.json")
    assert_includes html, %(<tr data-row data-id="Z000001")
    assert_includes assert_vote_toc_resolves(html), "write-h"
    # The title's "<kk>" can't close the facts' script tag.
    facts = html[%r{<script type="application/json" data-letter>(.*?)</script>}m, 1]
    refute_includes facts, "<"
    assert_includes JSON.parse(facts)["about"], "<kk>"
    contacts = JSON.parse(pages["/assets/data/contacts.json"])
    assert_equal ["Z000001"], contacts["house"].values.map { |m| m["id"] }
    assert_equal "website", contacts["house"]["AL-4"]["contact_kind"]
    # Seats from the real 119th Congress district map.
    assert_equal 435, contacts["places"]["house"].size
    assert_equal "Alabama's 4th District", contacts["places"]["house"]["AL-4"]
  end

  def test_no_zip_lookup_no_tool
    pages = build_site([EscapingTest::MEMBER], [[EscapingTest::VOTE, EscapingTest::DOC]], congress: 99,
                       files: "{index.html,contacts.json}")
    html = pages["/votes/119/house/1/1/index.html"]
    refute_includes html, "data-write"
    refute_includes html, "#write-h"
    refute pages.key?("/assets/data/contacts.json")
  end
end
