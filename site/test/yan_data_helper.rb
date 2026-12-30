# Shared setup for the yan_data_*_test.rb files: requires, the extra-pages hook,
# SiteBuild and the fixtures more than one file uses. Run them all with
# `make sitetest` (yan_data_test.rb).

require "minitest/autorun"
require "jekyll"
require "yaml"
require "json"
require "tmpdir"
require "fileutils"
require_relative "../_plugins/yan_data"

# build_site's extra pages, added once the source is read.
Jekyll::Hooks.register :site, :post_read do |site|
  site.config.fetch("test_pages", []).each do |dir, name, data|
    site.pages << Jekyll::PageWithoutAFile.new(site, site.source, dir, name).tap do |p|
      p.content = "<p>Test page</p>"
      p.data.merge!(data) if data
    end
  end
  # build_site's site_data: _data files a test stands in for (a nil value leaves one out).
  site.config.fetch("test_site_data", {}).each { |name, value| site.data[name] = value }
end

# Builds the site from a small export written to a temp dir.
module SiteBuild
  SOURCE = File.expand_path("..", __dir__)

  # Every link in a vote page's "On this page" row goes to an id on that page;
  # returns the linked ids, so a test can check which groups are listed.
  def assert_vote_toc_resolves(html)
    toc = html[%r{<nav class="jumpnav small" aria-label="On this page" data-jumpnav[^>]*>(.*?)</nav>}m, 1]
    refute_nil toc
    links = toc.scan(/href="#([^"]+)"/).flatten
    links.each { |id| assert_includes html, %(id="#{id}"), "On this page links ##{id}, not on the page" }
    links
  end

  # A page without its footer, so a test sees only the page's own links.
  def without_footer(html)
    html.sub(%r{<footer.*</footer>}m, "")
  end

  # Returns { "/path/index.html" => html } for every page built from these
  # members and [vote, vote file] pairs, plus a floor schedule export, a build
  # time (Eastern) and members' bill files ({ bioguide_id => file }) when given.
  # `pages` adds pages the source doesn't have, as [[dir, name]] pairs; `cards`
  # is the link card folder, relative to the source (none by default);
  # `corrections` is corrections.json's list, `committees` committees.json's and
  # `closed_meetings` closed_meetings.json's, `hearings` hearings.json's,
  # `open_meetings` open_meetings.json's and `court`
  # supreme_court_arguments.json's (no file by default). `site_data` replaces
  # files in the source's _data ({ "most_viewed" => {...} }), read at deploy.
  # `config` overrides _config.yml settings ({ "youtube_live_status" => "" }).
  def build_site(members, votes, files: "*.html", schedule: nil, time: nil, member_files: {}, pages: [], cards: nil,
                 site_data: {},
                 congress: 119, corrections: nil, committees: nil, closed_meetings: nil, hearings: nil,
                 open_meetings: nil,
                 senate_actions: nil, laws: nil, awaiting: nil, court: nil, funnel: nil, session_days: nil,
                 voice_confirmations: nil, bill_files: {}, lobbying_files: {}, config: {})
    Dir.mktmpdir do |tmp|
      data = File.join(tmp, "data")
      FileUtils.mkdir_p([File.join(data, "votes"), File.join(data, "members"), File.join(data, "bills"),
                         File.join(data, "lobbying")])
      write = ->(path, obj) { File.write(File.join(data, path), JSON.generate(obj)) }
      write.call("meta.json", { "congress" => congress, "has_sponsored_bills" => true })
      members = members.map { |m| { "last_congress" => congress }.merge(m) }
      write.call("members.json", { "members" => members })
      write.call("votes.json", { "votes" => votes.map(&:first) })
      votes.each { |v, doc| write.call("votes/#{v["vote_id"]}.json", doc) }
      members.each do |m|
        file = member_files.fetch(m["bioguide_id"], { "sponsored" => [], "cosponsored" => [] })
        # Bills given as a plain list are the 119th's; the export groups them by Congress.
        file = file.to_h do |k, v|
          grouped = %w[sponsored cosponsored].include?(k) && v.is_a?(Array) && !v.first&.key?("bills")
          [k, grouped ? [{ "congress" => 119, "bills" => v }] : v]
        end
        write.call("members/#{m["bioguide_id"]}.json", file)
      end
      # bill ID ("119-hr-1") -> its bills/{id}.json, for a measure whose chambers had differences.
      bill_files.each { |id, doc| write.call("bills/#{id}.json", doc) }
      # bill ID -> its lobbying/{id}.json, for a measure a lobbying report names.
      lobbying_files.each { |id, doc| write.call("lobbying/#{id}.json", doc) }
      write.call("floor_schedule.json", schedule) if schedule
      write.call("corrections.json", { "corrections" => corrections }) if corrections
      write.call("committees.json", { "committees" => committees }) if committees
      write.call("closed_meetings.json", { "meetings" => closed_meetings }) if closed_meetings
      write.call("hearings.json", { "hearings" => hearings }) if hearings
      write.call("open_meetings.json", { "meetings" => open_meetings }) if open_meetings
      write.call("senate_floor_actions.json", { "actions" => senate_actions }) if senate_actions
      write.call("senate_voice_confirmations.json", { "days" => voice_confirmations }) if voice_confirmations
      if laws || awaiting
        write.call("laws_and_vetoes.json", { "outcomes" => laws || [], "awaiting" => awaiting || [] })
      end
      write.call("supreme_court_arguments.json", { "arguments" => court }) if court
      write.call("bill_funnel.json", funnel) if funnel
      write.call("session_days.json", session_days) if session_days

      overrides = config
      config = {
        "source" => SOURCE, "destination" => File.join(tmp, "_site"), "yan_data" => data,
        "plugins_dir" => File.join(tmp, "none"), # yan_data.rb is already loaded above
        "quiet" => true
      }
      config["time"] = time if time
      # Never the real assets/cards/, which `yan cards` fills with cards for real vote IDs.
      config["yan_cards"] = cards || "assets/no-cards"
      config["test_pages"] = pages
      # Never a local copy of a file read at deploy (`yan most-viewed`).
      config["test_site_data"] = { "most_viewed" => nil }.merge(site_data)
      config.merge!(overrides)
      site = Jekyll::Site.new(Jekyll.configuration(config))
      site.process
      Dir[File.join(tmp, "_site", "**", files)].to_h { |f| [f.delete_prefix("#{tmp}/_site"), File.read(f)] }
    end
  end
end

# Fixtures more than one file uses, kept under the test classes that first
# defined them, which reopen these classes for their tests.

class ProcedureTest < Minitest::Test
  PROCEDURES = YAML.load_file(File.expand_path("../_data/procedures.yml", __dir__))
end

class EscapingTest < Minitest::Test
  MEMBER = {
    "bioguide_id" => "Z000001", "official_full_name" => %q(Jane "JJ" <jj> O'Jay & Doe), "first_name" => "Jane",
    "last_name" => "Doe", "party" => "R", "caucus_party" => "R", "chamber" => "house", "state" => "AL",
    "district" => 4, "is_current" => true, "is_voting_member" => true,
    # Links holding the quoted name too, so the escaping check covers their attributes.
    "website_url" => 'https://example.house.gov/?n="jj"', "phone" => "202-225-0000", "phone_tel" => "+12022250000",
    "office" => "1 Example House Office Building", "x_url" => 'https://x.com/"jj"', "mastodon_url" => "https://example.social/@ex"
  }.freeze

  VOTE = {
    "vote_id" => "h119-1-0001", "congress" => 119, "chamber" => "house", "session" => 1, "roll_number" => 1,
    "vote_date" => "2025-01-03", "question" => "On Passage", "result" => "Passed", "bill_type" => "hr",
    "measure_title" => %q(A bill to name the "KK" <kk> O'Kay & Co Post Office), "sponsor_bioguide_id" => "Z000001",
    # Shows the summary section and its "Introduced by" sponsor line.
    "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/house-bill/1",
    # Puts the title and the member's name in the home page's closest and
    # against-majority modules too.
    "yea_count" => 0, "nay_count" => 1, "yeas_needed" => 1, "required_share" => "1/2",
    "bot_posts" => true, "against_party_majority_count" => 1
  }.freeze

  DOC = {
    "positions" => { "Z000001" => "Nay" }, "party_totals" => { "R" => { "no" => 1 } },
    # A caucus majority the member voted against, so the against-majority lists name them.
    "caucus_majority_position" => { "R" => "yes" },
    "against_party_majority" => [{ "bioguide_id" => "Z000001", "position" => "Nay" }], "summary" => nil
  }.freeze
end

class MemberCosponsoredTest < Minitest::Test
  BILL = {
    "measure_label" => "S. 7", "title" => "A bill to rename a post office", "introduced_date" => "2025-02-01",
    "congress_gov_url" => "https://www.congress.gov/bill/119th-congress/senate-bill/7",
    "latest_action_date" => "2025-03-04", "latest_action_text" => "Read twice and referred to committee.",
    "latest_vote_id" => "h119-1-0001"
  }.freeze
end

class MemberCongressesTest < Minitest::Test
  STATS_119 = { "roll_calls" => 685, "votes_cast" => 665, "missed_votes" => 20, "missed_votes_pct" => 2.9,
                "party_majority_votes" => 662, "with_party_majority_pct" => 98.0 }.freeze
end

# One House item in a floor schedule export.
module HouseItem
  def house(id, label, title, bill_type: nil, url: nil, vote_id: nil)
    { "chamber" => "house", "item_id" => id, "week_date" => "2026-11-09",
      "category" => "Items that may be considered under suspension of the rules", "question" => nil,
      "measure_number" => label, "bill_type" => bill_type, "measure_label" => label, "title" => title,
      "amends" => nil, "congress_gov_url" => url, "vote_id" => vote_id }
  end
end

class MeetingLinesTest < Minitest::Test
  # The House is in session: its sitting under way isn't "last met", and it
  # has no next time. The Senate's last and next sittings are pro forma.
  DAYS = {
    "house" => [
      { "date" => "2026-12-16", "congress" => 119, "convened_at" => "2026-12-16T10:00:00-05:00",
        "adjourned_at" => "2026-12-17T00:05:41-05:00", "pro_forma" => nil },
      { "date" => "2026-12-17", "congress" => 119, "convened_at" => "2026-12-17T09:00:00-05:00",
        "adjourned_at" => "2026-12-17T14:23:34-05:00", "pro_forma" => nil },
      { "date" => "2026-12-21", "congress" => 119, "convened_at" => "2026-12-21T09:00:00-05:00",
        "adjourned_at" => nil, "pro_forma" => nil }
    ],
    "senate" => [
      { "date" => "2026-12-21", "congress" => 119, "convened_at" => "2026-12-21T10:00:39-05:00",
        "adjourned_at" => "2026-12-21T10:01:17-05:00", "pro_forma" => true },
      { "date" => "2026-12-19", "congress" => 119, "convened_at" => "2026-12-19T09:00:00-05:00",
        "adjourned_at" => "2026-12-20T04:24:00-05:00", "pro_forma" => false }
    ]
  }.freeze

  STATUS = {
    "house" => { "convened_at" => "2026-12-21T09:00:00-05:00", "next_convene_at" => nil, "next_convene_pro_forma" => nil },
    "senate" => { "convened_at" => nil, "next_convene_at" => "2026-12-24T07:00:00-05:00", "next_convene_pro_forma" => true }
  }.freeze
end

class SenateActionsTest < Minitest::Test
  ODD = %q(A bill to name the "Ss" <ss> O'Ess & Co Post Office)
end
