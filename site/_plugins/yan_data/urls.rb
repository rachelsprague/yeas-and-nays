# Part of _plugins/yan_data.rb (which loads every part): page URLs and outside links.

module Yan
  # Stops the build on a field that isn't a positive integer or a known
  # chamber, rather than writing it into the page's path.
  def self.vote_url(v)
    ok = %w[congress session roll_number].all? { |k| v[k].is_a?(Integer) && v[k].positive? }
    raise ArgumentError, "vote #{v["vote_id"].inspect}: bad URL fields" unless ok && CHAMBER_NAMES.key?(v["chamber"])

    "/votes/#{v["congress"]}/#{v["chamber"]}/#{v["session"]}/#{v["roll_number"]}/"
  end

  def self.member_url(id)
    "/members/#{id}/"
  end

  COMMITTEE_CHAMBERS = { "house" => "House", "senate" => "Senate", "joint" => "Joint" }.freeze

  # Stops the build on a committee ID outside staging's pattern ([HSJ] and three
  # letters; a subcommittee adds two digits to its committee's), rather than
  # writing it into a page path or anchor.
  def self.committee_url(id)
    raise ArgumentError, "committee #{id.inspect}: bad ID" unless id.is_a?(String) && id.match?(/\A[HSJ][A-Z]{3}\z/)

    "/committees/#{id}/"
  end

  def self.subcommittee_anchor(id, parent_id)
    raise ArgumentError, "subcommittee #{id.inspect}: bad ID" unless id.is_a?(String) && id.match?(/\A#{parent_id}\d{2}\z/)

    id
  end

  # A link from the data, kept only as a web address: escaping keeps it inside
  # its href, but a "javascript:" or other scheme would still run when clicked.
  def self.web_url(url)
    url if url.is_a?(String) && url.match?(%r{\Ahttps?://}i)
  end

  # A Congress.gov bill page's text tab: "/text" ends the path, ahead of any
  # query or fragment ("…/house-bill/1?s=1" -> "…/house-bill/1/text?s=1").
  def self.text_url(url)
    url && url.sub(%r{/?(?=[?#]|\z)}, "/text")
  end
end
