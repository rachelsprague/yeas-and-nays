# Loads the pipeline's JSON (data/out/) and generates a page per vote and per
# member. All counts and definitions come from the pipeline; this file only
# joins and arranges them for display.
#
#   site.data["meta"]      data/out/meta.json
#   site.data["votes"]     data/out/votes.json, newest first, each with a url
#   site.data["topic_measures"]  each procedures.yml topic's measures and their roll calls, for its
#                          explainer (Yan.topic_measures)
#   site.data["members"]   data/out/members.json, sorted by name, each with a url
#   site.data["leads"]     the newest vote overall and per chamber, prepared for display
#   site.data["vote_volume"]  roll calls per week by chamber and kind of vote (Yan.vote_volume)
#   site.data["policy_volume"]  roll calls by policy area, chamber and kind of vote (Yan.policy_volume)
#   site.data["party_majorities"]  each caucus's majority by chamber and kind of vote, for /votes/parties/
#                          (Yan.party_majorities); nil until the export carries each caucus's Yeas and Nays
#   site.data["trends"]    data/out/trends.json by chamber and month, for /trends/ (Yan.trends); nil until exported
#   site.data["policy_areas"]  each policy area's measures, for /policy-areas/ and a page per area (Yan.policy_areas)
#   site.data["policy_area_urls"]  each policy area's page, by area name
#   site.data["district_map"]  site/_maps/{congress}.json with each district's member (Yan.district_map)
#   site.data["zip_lookup"]  the URL of that map's ZIP code lookup, or nil when there's none
#   site.data["contacts"]  the URL of /assets/data/contacts.json (Yan.contacts) for vote pages'
#                          "Write to your members", or nil without a ZIP code lookup
#   site.data["meetings"]  each chamber's last and next sitting, for the home page (Yan.meeting_lines)
#   site.data["home"]      the home page's modules: week, closest, against, new_members; leaders (shown on /members/)
#   site.data["record_corrections"]  data/out/corrections.json for /corrections/ (Yan.record_corrections)
#   site.data["committees"]  data/out/committees.json, each with a url and members by side (Yan.committees_view)
#   site.data["closed_meetings"]  data/out/closed_meetings.json: upcoming, recent and today's (Yan.closed_meetings)
#   site.data["hearings"]  data/out/hearings.json, with open_meetings.json's markups and business
#                          meetings: this week's, by day (Yan.hearings); each committee
#                          page's are in its committee's "hearings"
#   site.data["senate_actions"]  data/out/senate_floor_actions.json by day, with recent days (Yan.senate_actions)
#   site.data["voice_confirmations"]  data/out/senate_voice_confirmations.json: counts per day and in all
#                          (Yan.voice_confirmations)
#   site.data["laws"]      data/out/laws_and_vetoes.json by day, with the latest few (Yan.laws_and_vetoes)
#   site.data["awaiting_president"]  its measures presented to the President with no outcome yet
#                          (Yan.awaiting_president)
#   site.data["bill_funnel"]  data/out/bill_funnel.json for /bills/: the newest Congress's steps and a table
#                          per measure group (Yan.bill_funnel); nil until first exported
#   site.data["policy_area_introduced"]  data/out/policy_area_introduced.json's Congresses, for
#                          /policy-areas/: measures introduced and with a roll call, by area; [] until exported
#   site.data["court"]     data/out/supreme_court_arguments.json: upcoming and this term's argued, by day
#                          (Yan.court_arguments)
#
# Routes: /votes/{congress}/{chamber}/{session}/{roll}/ (roll numbers restart
# each session), /members/{bioguide_id}/, /committees/{committee_id}/,
# /policy-areas/{slug}/ and /bills/{congress}/{type}-{number}/ (each bill or
# resolution with a roll call).

require "date"
require "json"

# The helpers, one file per page area. Each part reopens module Yan; the order matters
# only where a constant is built from another part's (votes.rb's PATH_METHODS from
# senate_floor.rb).
require_relative "yan_data/core"
require_relative "yan_data/context"
require_relative "yan_data/senate_floor"
require_relative "yan_data/votes"
require_relative "yan_data/procedures"
require_relative "yan_data/schedule"
require_relative "yan_data/laws"
require_relative "yan_data/bill_funnel"
require_relative "yan_data/hearings"
require_relative "yan_data/court"
require_relative "yan_data/urls"
require_relative "yan_data/committees"
require_relative "yan_data/members"
require_relative "yan_data/maps"
require_relative "yan_data/activity"
require_relative "yan_data/home"
require_relative "yan_data/member_stats"
require_relative "yan_data/campaign_finance"
require_relative "yan_data/lobbying"
require_relative "yan_data/policy_areas"
require_relative "yan_data/bills"
require_relative "yan_data/trends"
require_relative "yan_data/report_cards"
require_relative "yan_data/summary"
require_relative "yan_data/contacts"
require_relative "yan_data/pages"
require_relative "yan_data/filters"

module Yan
  # Builds the site's data and pages from the export. generate runs one step per area,
  # in the order below: a step may use only what the steps before it set (on the
  # Context, or in site.data). A new feature adds a step method and one line to generate.
  class Generator < Jekyll::Generator
    safe true
    priority :highest

    def generate(site)
      ctx = Context.new(site)
      prepare_members(ctx)
      build_vote_pages(ctx)
      build_committees(ctx)
      read_exports(ctx)
      build_member_pages(ctx)
      build_floor_schedule(ctx)
      build_meetings_and_court(ctx)
      publish_site_data(ctx)
      build_policy_areas(ctx)
      build_home_and_board(ctx)
    end

    private

    # Adds each member's display fields and sorts them; ctx.by_id indexes them.
    def prepare_members(ctx)
      meta = ctx.meta
      members = ctx.members
      members.each do |m|
        MEMBER_LINKS.each { |key| m[key] = Yan.web_url(m[key]) if m.key?(key) }
        m["url"] = Yan.member_url(m["bioguide_id"])
        m["name"] = Yan.member_name(m)
        m["seat"] = Yan.seat(m)
        m["party_name"] = PARTY_NAMES[m["party"]]
        m["caucus_name"] = CAUCUS_NAMES.fetch(m["caucus_party"], m["caucus_party"])
        m["state_name"] = STATE_NAMES.fetch(m["state"], m["state"])
        m["initials"] = Yan.initials(m)
        m["chamber_name"] = m["chamber"] == "senate" ? "U.S. Senate" : "U.S. House"
        m["where"] = Yan.where(m)
        m["service_line"] = Yan.service_line(m)
        m["accounts"] = Yan.accounts(m)
        m["website_label"] = Yan.website_label(m["website_url"])
        # Exports before per-Congress stats had neither field: their stats are meta's Congress.
        m["last_congress"] ||= meta["congress"]
        m["earlier_congresses"] = (m["congresses"] || []).select do |c|
          c["congress"].to_i != m["last_congress"].to_i && c["roll_calls"]
        end
      end
      medians = Yan.chamber_medians(members, meta["congress"])
      Yan.median_members(members, meta["congress"]).each_value { |ms| ms.each { |m| m["in_median"] = true } }
      members.each { |m| m["median"] = medians[m["chamber"]] if m["last_congress"].to_i == meta["congress"].to_i }
      members.sort_by! { |m| [m["last_name"].to_s, m["first_name"].to_s, m["bioguide_id"]] }
      ctx.by_id = members.to_h { |m| [m["bioguide_id"], m] }
    end

    # Each vote's fields, view and page, each measure's page, and each member's positions
    # (ctx.positions_by_member, for their pages).
    def build_vote_pages(ctx)
      site = ctx.site
      meta = ctx.meta
      votes = ctx.votes
      by_id = ctx.by_id
      positions_by_member = Hash.new { |h, k| h[k] = [] }
      views = {}
      vote_pages = {}
      measure_areas = Yan.measure_areas(votes)
      # Slugs of the areas that get a page (Yan.policy_areas), for member pages' links.
      area_slugs = measure_areas.values.map { |area, _| Yan.area_slug(area) }.uniq
      votes.each do |v|
        v["url"] = Yan.vote_url(v)
        v["source_url"] = Yan.web_url(v["source_url"])
        v["congress_gov_url"] = Yan.web_url(v["congress_gov_url"])
        v["congress_gov_text_url"] = Yan.text_url(v["congress_gov_url"])
        v["chamber_name"] = CHAMBER_NAMES[v["chamber"]]
        v["bill_url"] = Yan.bill_url(v)
        v["procedure"] = Yan.procedure(v, site.data["procedures"] || {})
        v["topics"] = Yan.topics(v, site.data["procedures"] || {})
        # What /votes/ filters by (the groupings of the /activity/ charts).
        v["kind"] = Yan.vote_kind(v.dig("procedure", "key"))
        v["area_row"] = Yan.policy_row(v)
        v["caucus_sides"] = Yan.caucus_sides(v)
        # Its measure's policy area and that area's page (Yan.measure_areas), when it has one.
        if (area = measure_areas.dig(Yan.measure_key(v), 0))
          v["policy_area_page"] = { "area" => area, "url" => Yan.policy_area_url(area) }
        end
        doc = ctx.read("votes/#{v["vote_id"]}.json")
        as_of = Yan.members_as_of(doc, by_id)
        v["result_label"] = Yan.result_label(v, as_of)
        view = Yan.vote_view(v, doc, as_of, by_id)
        # For a <script type="application/json">: no "<" can close it.
        view["letter_json"] = JSON.generate(Yan.letter_facts(v)).gsub("<", "\\u003c")
        # The vote page map's shapes (scripts/build_vote_map.py); the table shows either way.
        # A file without members_as_of_vote has only latest districts, so just meta's Congress gets a map.
        map_src = "/assets/maps/#{v["congress"].to_i}.json"
        seats_known = doc.key?("members_as_of_vote") || v["congress"].to_i == meta["congress"].to_i
        if view["state_map"] && seats_known && File.exist?(File.join(site.source, map_src))
          view["state_map"]["src"] = map_src
        end
        views[v["vote_id"]] = view

        against_ids = doc["against_party_majority"].to_h { |a| [a["bioguide_id"], true] }
        rows = doc["positions"].map do |id, raw|
          m = as_of[id] || {}
          kind = Yan.position_kind(raw)
          positions_by_member[id] << { "vote" => v, "position" => raw, "against" => against_ids.key?(id),
                                       "caucus" => m["caucus_party"],
                                       "majority" => (mp = doc["caucus_majority_position"][m["caucus_party"]]) && view["words"][mp] }
          { "id" => id, "name" => m["name"], "sort" => [m["last_name"].to_s, m["first_name"].to_s],
            "party" => m["party"], "state" => m["state"], "seat" => m["seat"],
            "position" => raw, "mark" => MARKS[kind] }
        end
        rows.sort_by! { |r| r["sort"] }
        rows.each { |r| r.delete("sort") }
        site.pages << (vote_pages[v["vote_id"]] = VotePage.new(site, view, rows))
      end
      # Each vote's view is built in the loop above, so the measure tables come after it.
      Yan.measure_votes(votes, views).each { |id, group| vote_pages[id].data["measure_votes"] = group }
      votes.select { |v| v["bill_url"] }.group_by { |v| v["bill_url"] }.each_value do |list|
        id = Yan.bill_id(list.first)
        versions = ctx.read_optional("bills/#{id}.json")
        lobbying = ctx.read_optional("lobbying/#{id}.json")
        site.pages << BillPage.new(site, Yan.bill_page(list, views, versions, lobbying))
      end
      ctx.positions_by_member = positions_by_member
      ctx.views = views
      ctx.vote_pages = vote_pages
      ctx.measure_areas = measure_areas
      ctx.area_slugs = area_slugs
      ctx.resolutions = Yan.member_resolutions(site.data["member_resolutions"], votes, views)
    end

    # Absent until the pipeline first exports it: then /committees/ says so and no committee pages are built.
    def build_committees(ctx)
      committees = Yan.committees_view((ctx.read_optional("committees.json") || {})["committees"], ctx.by_id)
      committees.each { |c| ctx.site.pages << CommitteePage.new(ctx.site, c) }
      ctx.committees = committees
      ctx.committees_by_id = committees.to_h { |c| [c["committee_id"], c] }
      ctx.site.data["committees"] = committees
    end

    # The exports that only need the votes: each is absent until the pipeline first writes it.
    def read_exports(ctx)
      data = ctx.site.data
      votes_by_id = ctx.votes_by_id
      data["record_corrections"] = Yan.record_corrections((ctx.read_optional("corrections.json") || {})["corrections"], votes_by_id)
      data["senate_actions"] = Yan.senate_actions((ctx.read_optional("senate_floor_actions.json") || {})["actions"],
                                                  votes_by_id)
      data["voice_confirmations"] = Yan.voice_confirmations(
        (ctx.read_optional("senate_voice_confirmations.json") || {})["days"])
      laws_doc = ctx.read_optional("laws_and_vetoes.json") || {}
      data["laws"] = Yan.laws_and_vetoes(laws_doc["outcomes"], votes_by_id)
      # site.time is Eastern (timezone in _config.yml).
      data["awaiting_president"] = Yan.awaiting_president(laws_doc["awaiting"], votes_by_id, ctx.site.time)
      # /bills/ says the counts aren't available yet until it's exported.
      data["bill_funnel"] = Yan.bill_funnel(ctx.read_optional("bill_funnel.json"))
      # Empty until the bill status data has policy areas; /policy-areas/ leaves its section
      # out until a Congress is listed.
      data["policy_area_introduced"] = (ctx.read_optional("policy_area_introduced.json") || {})["congresses"] || []
    end

    # One page per member with votes: their bills, committees, map and charts.
    def build_member_pages(ctx)
      site = ctx.site
      meta = ctx.meta
      votes_by_id = ctx.votes_by_id
      by_id = ctx.by_id
      chamber_months = Yan.chamber_months(ctx.votes)
      map_file = File.join(site.source, "_maps", "#{meta["congress"]}.json")
      ctx.district_map = File.exist?(map_file) && JSON.parse(File.read(map_file))
      map_index = Yan.member_map_index(ctx.district_map)

      # Newest first already (votes.json order), so each member's list is too.
      ctx.members.each do |m|
        list = ctx.positions_by_member[m["bioguide_id"]]
        next if list.empty?

        bills = ctx.read_optional("members/#{m["bioguide_id"]}.json") || {}
        # The last Congress's list is nil until first fetched; the page leaves it out, and
        # shows only earlier Congresses' lists, if any.
        lists = %w[sponsored cosponsored].each_with_object({}) do |kind, h|
          h[kind] = Yan.congress_bills(bills[kind], m["last_congress"])
          h["#{kind}_earlier"] = Yan.earlier_congress_bills(bills[kind], m["last_congress"])
        end
        [*lists["sponsored"], *lists["cosponsored"],
         *(lists["sponsored_earlier"] + lists["cosponsored_earlier"]).flat_map { |g| g["bills"] }].each do |b|
          b["congress_gov_url"] = Yan.web_url(b["congress_gov_url"])
          vote = b["latest_vote_id"] && votes_by_id[b["latest_vote_id"]]
          b["vote_url"] = vote && vote["url"]
        end
        # Who introduced each cosponsored bill (nil until known, or for a member not on the site).
        [*lists["cosponsored"], *lists["cosponsored_earlier"].flat_map { |g| g["bills"] }].each do |b|
          s = by_id[b["sponsor_bioguide_id"]]
          b["sponsor"] = s && { "name" => s["name"], "url" => s["url"], "bioguide_id" => s["bioguide_id"],
                                "initials" => s["initials"] }
        end
        lists["sponsored_areas"] = Yan.member_areas(lists["sponsored"])
        lists["cosponsored_areas"] = Yan.member_areas(lists["cosponsored"])
        lists["bio"] = Yan.member_bio(bills["bio"])
        lists["campaign_finance"] = Yan.member_campaign_finance(bills["campaign_finance"], m)
        lists["committees"] = Yan.member_committees(bills["committees"], ctx.committees_by_id)
        lists["resolutions"] = ctx.resolutions.fetch(m["bioguide_id"], [])
        # Current members only, and they hold seats in meta's Congress, whose map this is.
        lists["map"] = Yan.member_map(m, map_index)
        lists["map"]["congress"] = meta["congress"] if lists["map"]
        congress = m["last_congress"].to_i
        this_congress = list.select { |p| p["vote"]["congress"].to_i == congress }
        months = Yan.member_chamber_months(this_congress, chamber_months, congress)
        lists["months"] = Yan.member_months(this_congress, months)
        lists["majority_months"] = Yan.member_majority_months(this_congress, months)
        lists["majority_basis"] = Yan.majority_basis(m, this_congress)
        lists["vote_areas"] = Yan.member_vote_areas(bills["votes_by_area"], congress, ctx.area_slugs)
        lists["agreement"] = Yan.member_agreement(bills["agreement"], congress, by_id)
        lists["activity"] = Yan.member_activity(
          list, [*lists["sponsored"], *lists["sponsored_earlier"].flat_map { |g| g["bills"] }],
          [*lists["cosponsored"], *lists["cosponsored_earlier"].flat_map { |g| g["bills"] }]
        )
        lists["activity_shown"] = Yan::ACTIVITY_SHOWN
        m["has_page"] = true
        site.pages << MemberPage.new(site, m, lists)
      end
    end

    # Absent until the pipeline first ingests the floor schedules.
    def build_floor_schedule(ctx)
      data = ctx.site.data
      schedule = ctx.read_optional("floor_schedule.json") || { "items" => [] }
      schedule["items"].each { |item| item["congress_gov_url"] = Yan.web_url(item["congress_gov_url"]) }
      data["schedule"] = Yan.schedule_view(schedule, ctx.votes_by_id, ctx.site.time)
      data["live_floor"] = Yan.live_floor(schedule["floor_status"])
      # For the notes written from floor data (_plugins/notes.rb).
      data["floor_status"] = schedule["floor_status"]
      # Absent until the pipeline first logs session days.
      data["meetings"] = Yan.meeting_lines(ctx.read_optional("session_days.json"), schedule["floor_status"], ctx.site.time)
      # site.time is Eastern (timezone in _config.yml), the floor's own clock.
      data["schedule_calendar"] = Yan.schedule_calendar(data["schedule"], ctx.votes, ctx.site.time,
                                                        schedule["senate_next_convene_et"])
    end

    # Committee meetings, hearings and Supreme Court arguments: each absent until the pipeline first exports it.
    def build_meetings_and_court(ctx)
      site = ctx.site
      site.data["closed_meetings"] = Yan.closed_meetings((ctx.read_optional("closed_meetings.json") || {})["meetings"],
                                                         ctx.committees_by_id, site.time)
      # open_meetings.json is listed with the hearings.
      hearings = Yan.hearings((ctx.read_optional("hearings.json") || {})["hearings"], ctx.committees_by_id, site.time,
                              (ctx.read_optional("open_meetings.json") || {})["meetings"])
      site.data["hearings"] = hearings
      # Each committee page shows its own (the pages share the committee hashes, so this reaches them).
      ctx.committees.each { |c| c["hearings"] = hearings["by_committee"][c["committee_id"]] }
      site.data["court"] = Yan.court_arguments(
        (ctx.read_optional("supreme_court_arguments.json") || {})["arguments"], site.time
      )
    end

    # The members, votes and charts' data, the dictionary's pages, report cards and the district map.
    def publish_site_data(ctx)
      site = ctx.site
      meta = ctx.meta
      members = ctx.members
      votes = ctx.votes
      data = site.data
      data["meta"] = meta
      data["dictionary"] = Yan.dictionary(data["procedures"] || {})
      data["dictionary"].each { |e| site.pages << DictionaryTermPage.new(site, e) }
      data["members"] = members
      data["report_cards"] = Yan.report_cards(members, meta["congress"])
      # Member pages render after this, so each listed member's page gets its row.
      data["report_cards"].each_value do |card|
        card["rows"].each { |row| row["member"]["report_card"] = Yan.member_report_card(card, row) }
      end
      data["report_cards_measures"] = Yan::REPORT_CARD_MEASURES
      data["district_map"] = Yan.district_map(ctx.district_map, members)
      # The map's ZIP code lookup (scripts/build_zip_lookup.py), fetched by the browser on a search.
      zip_file = "/assets/maps/zip-#{meta["congress"]}.json"
      data["zip_lookup"] = zip_file if File.exist?(File.join(site.source, zip_file))
      # Vote pages' "Write to your members" finds members by that lookup's seats.
      if data["zip_lookup"]
        site.pages << ContactsFile.new(site, Yan.contacts(members, (ctx.district_map || {})["districts"] || []))
        data["contacts"] = "/assets/data/contacts.json"
      end
      data["votes"] = votes
      data["topic_measures"] = Yan.topic_measures(votes, data["procedures"] || {})
      data["vote_kinds"] = Yan::VOTE_KINDS.map { |k| k.slice("key", "label") }
      data["vote_volume"] = Yan.vote_volume(votes)
      data["policy_volume"] = Yan.policy_volume(votes)
      data["party_majorities"] = Yan.party_majorities(votes)
      # /trends/ says the counts aren't available yet until it's exported.
      data["trends"] = Yan.trends((ctx.read_optional("trends.json") || {})["months"])
    end

    # The policy areas' pages, each vote's related measures, and the /activity/ votes file.
    def build_policy_areas(ctx)
      site = ctx.site
      data = site.data
      data["policy_areas"] = Yan.policy_areas(ctx.measure_areas)
      data["policy_areas"].each { |a| site.pages << PolicyAreaPage.new(site, a) }
      areas_by_slug = data["policy_areas"].to_h { |a| [a["slug"], a] }
      ctx.votes.each do |v|
        related = Yan.related_measures(v, areas_by_slug)
        ctx.vote_pages[v["vote_id"]].data["related_measures"] = related if related
      end
      # Each area's page, by name, for the /activity/ table and the home page's list:
      # only names a page is under, so every link has a page.
      data["policy_area_urls"] = data["policy_areas"].to_h { |a| [a["area"], a["url"]] }
      site.pages << ActivityVotesFile.new(site, Yan.activity_votes(ctx.votes))
    end

    # The home page's modules and the board's screens, built from everything above.
    def build_home_and_board(ctx)
      site = ctx.site
      data = site.data
      votes = ctx.votes
      views = ctx.views
      data["leads"] = {
        "all" => views[votes.first["vote_id"]],
        "house" => (v = votes.find { |x| x["chamber"] == "house" }) && views[v["vote_id"]],
        "senate" => (v = votes.find { |x| x["chamber"] == "senate" }) && views[v["vote_id"]]
      }
      data["home"] = {
        "week" => Yan.home_week(data["vote_volume"]),
        "closest" => Yan.closest_votes(votes, views),
        "against" => Yan.against_votes(votes, views),
        "leaders" => Yan.chamber_leaders(ctx.members),
        "new_members" => Yan.new_members(ctx.members, ctx.meta["congress"], site.time.to_date)
      }
      shown_items = data["schedule"]["house_weeks"].flat_map { |w| w["groups"].flat_map { |g| g["items"] } }
      data["quiet"] = Yan.quiet_since(shown_items, votes, site.time)
      data["board"] = { "breakdowns" => Yan.board_breakdowns(votes, views, site.time), "updated" => Yan.updated_label(site.time),
                        "today" => Yan.board_today(shown_items, votes, data["live_floor"], site.time,
                                                   data["senate_actions"]["days"]),
                        "hearings" => Yan.board_hearings(data["hearings"]["week"]),
                        "court" => Yan.board_court(data["court"], site.time) }
    end
  end
end
