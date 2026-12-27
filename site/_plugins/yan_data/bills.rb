# Part of _plugins/yan_data.rb (which loads every part): bill pages and members' resolutions.

module Yan
  # Congress.gov's names for each kind of measure.
  BILL_TYPE_NAMES = {
    "hr" => "House bill", "s" => "Senate bill", "hres" => "House resolution", "sres" => "Senate resolution",
    "hjres" => "House joint resolution", "sjres" => "Senate joint resolution",
    "hconres" => "House concurrent resolution", "sconres" => "Senate concurrent resolution"
  }.freeze

  # "/bills/119/hr-1234/" for a vote on a bill or resolution, or nil for one on
  # no bill (a nomination, a quorum call) or with a type or number that won't
  # make a safe address.
  def self.bill_url(v)
    type, number = v["bill_type"].to_s, v["bill_number"].to_s
    return nil unless BILL_TYPE_NAMES.key?(type) && number.match?(/\A[1-9]\d*\z/) &&
                      v["congress"].is_a?(Integer) && v["congress"].positive?

    "/bills/#{v["congress"]}/#{type}-#{number}/"
  end

  # The measure's ID in the export ("119-hr-1"), naming its bills/{id}.json, or
  # nil when Yan.bill_url refuses its fields.
  def self.bill_id(v)
    bill_url(v) && "#{v["congress"]}-#{v["bill_type"]}-#{v["bill_number"]}"
  end

  # A page per bill or resolution with at least one roll call, at
  # Yan.bill_url, from its roll calls (any order) and each one's vote page view
  # (Yan.vote_view). Title, latest action, sponsor, path and CRS summary come
  # from its latest roll call, whose file is the freshest; a blank title or a
  # missing latest action falls back to the next newest roll call that has one.
  # The roll calls on it, both chambers, run in date order (Yan.measure_rows).
  # `versions` is its bills/{id}.json, when the chambers had differences to
  # resolve (Yan.bill_versions_view); `lobbying` is its lobbying/{id}.json, when a lobbying
  # report names it (Yan.bill_lobbying).
  def self.bill_page(list, views, versions = nil, lobbying = nil)
    newest = list.sort_by { |v| vote_order(v) }.reverse
    latest = newest.first
    view = views[latest["vote_id"]] || {}
    title = newest.map { |v| v["measure_title"].to_s.strip }.find { |t| !t.empty? }
    action = newest.find { |v| !v["latest_action_text"].to_s.strip.empty? }
    action_date = action && begin
      Date.iso8601(action["latest_action_date"]) if action["latest_action_date"].is_a?(String)
    rescue Date::Error
      nil
    end
    rows = measure_rows(list, views)
    counts = rows.map { |r| r["chamber"] }.tally
    { "url" => bill_url(latest), "congress" => latest["congress"], "label" => latest["measure_label"],
      "type_name" => BILL_TYPE_NAMES[latest["bill_type"]], "title" => title, "vote" => latest,
      "sponsor" => view["sponsor"], "introduced_date" => latest["introduced_date"],
      "cosponsor_count" => latest["cosponsor_count"], "policy_area_page" => latest["policy_area_page"],
      "latest_action" => action && { "text" => action["latest_action_text"].strip, "date" => action_date },
      "bill_path" => view["bill_path"], "summary" => view["summary"], "versions" => bill_versions_view(versions), "lobbying" => bill_lobbying(lobbying),
      "measure_votes" => { "rows" => rows, "house" => counts.fetch("House", 0), "senate" => counts.fetch("Senate", 0) } }
  end

  # A bill page's "Versions of ..." section, from its bills/{id}.json
  # (yan.export.bill_versions), or nil when there's no file or nothing in it
  # to show. Each text version keeps its name, date and links (Yan.web_url, so
  # only web addresses); each CRS summary its version, date and HTML, checked
  # again as on vote pages (Yan.summary_html; a blank one is left out). A
  # summary that repeats the one before has no text, and names the version
  # whose summary it repeats (the first in a run of repeats); one that would
  # repeat a left-out summary is left out too.
  def self.bill_versions_view(doc)
    return nil unless doc.is_a?(Hash)

    texts = Array(doc["text_versions"]).filter_map do |t|
      next unless t.is_a?(Hash) && t["version"].is_a?(String) && !t["version"].strip.empty?

      { "version" => t["version"].strip, "date" => iso_date(t["date"]),
        "text_url" => web_url(t["text_url"]), "pdf_url" => web_url(t["pdf_url"]) }
    end
    first_of_run = nil # the summary a repeat points to; nil after one left out
    summaries = Array(doc["summaries"]).filter_map do |s|
      next unless s.is_a?(Hash)

      version = s["version"].strip if s["version"].is_a?(String)
      version = nil if version.to_s.empty?
      entry = { "version" => version, "date" => iso_date(s["date"]) }
      if s["same_as_previous"] == true
        next unless first_of_run

        entry["same_as"] = first_of_run["version"]
      else
        html = summary_html(s["html"])
        first_of_run = nil
        next if html.nil? || blank_html?(html)

        entry["html"] = html
        first_of_run = entry
      end
      entry
    end
    return nil if texts.empty? && summaries.empty?

    { "texts" => texts, "summaries" => summaries }
  end

  # A YYYY-MM-DD string as a Date, or nil for anything else.
  def self.iso_date(value)
    Date.iso8601(value) if value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
  rescue Date::Error
    nil
  end

  # The kinds of resolution _data/member_resolutions.yml may list, each with
  # the explainer its member-page entry links (the censure page also defines
  # a reprimand).
  RESOLUTION_KINDS = {
    "censure" => { "url" => "/how/censure/", "label" => "How censure works" },
    "reprimand" => { "url" => "/how/censure/", "label" => "How censure works" },
    "expulsion" => { "url" => "/how/expulsion/", "label" => "How expulsion works" }
  }.freeze

  # Resolutions about a member, from the hand-kept _data/member_resolutions.yml
  # (each entry names a resolution and the member it is about), by bioguide ID:
  # each resolution's label, title, bill page, explainer and every roll call on
  # it in date order (Yan.measure_rows), newest resolution first. Call after
  # each vote's url and view are set. A malformed or repeated entry stops the
  # build. One whose resolution has no roll call in the export (a trimmed local
  # export) is left out; the data check (data_test.rb) fails on it against the
  # full export, as on a bioguide ID that isn't a member's.
  def self.member_resolutions(entries, votes, views)
    by_bill = votes.select { |v| v["bill_url"] }.group_by { |v| v["bill_url"] }
    seen = {}
    out = {}
    (entries || []).each_with_index do |e, i|
      url = member_resolution_url(e, i)
      raise ArgumentError, "member_resolutions.yml entry #{i + 1}: listed twice" if seen[[url, e["bioguide_id"]]]

      seen[[url, e["bioguide_id"]]] = true
      list = by_bill[url] or next
      newest = list.sort_by { |v| vote_order(v) }.reverse
      title = newest.map { |v| v["measure_title"].to_s.strip }.find { |t| !t.empty? }
      (out[e["bioguide_id"]] ||= []) << {
        "url" => url, "label" => newest.first["measure_label"], "title" => title,
        "more" => RESOLUTION_KINDS[e["kind"]], "rows" => measure_rows(list, views), "order" => vote_order(newest.first)
      }
    end
    out.each_value do |rs|
      rs.sort_by! { |r| r["order"] }.reverse!
      rs.each { |r| r.delete("order") }
    end
  end

  # An entry's bill page address (Yan.bill_url), or ArgumentError naming the
  # entry (counted from 1) and the field that's wrong.
  def self.member_resolution_url(e, i)
    where = "member_resolutions.yml entry #{i + 1}"
    raise ArgumentError, "#{where}: not a mapping" unless e.is_a?(Hash)

    bad = []
    bad << "congress" unless e["congress"].is_a?(Integer) && e["congress"].positive?
    bad << "bill_type" unless %w[hres sres].include?(e["bill_type"])
    bad << "bill_number" unless e["bill_number"].is_a?(Integer) && e["bill_number"].positive?
    bad << "kind" unless RESOLUTION_KINDS.key?(e["kind"])
    bad << "bioguide_id" unless e["bioguide_id"].is_a?(String) && e["bioguide_id"].match?(/\A[A-Z]\d{6}\z/)
    raise ArgumentError, "#{where}: bad #{bad.join(", ")}" unless bad.empty?

    bill_url(e)
  end
end
