# Part of _plugins/yan_data.rb (which loads every part): Liquid filters.

module Yan
  module Filters
    AP_MONTHS = %w[Jan. Feb. March April May June July Aug. Sept. Oct. Nov. Dec.].freeze

    # AP style date: "Nov. 10, 2026".
    def ap_date(input)
      d = input.is_a?(String) ? Date.parse(input) : input.to_date
      "#{AP_MONTHS[d.month - 1]} #{d.day}, #{d.year}"
    end

    def self.ap_date(input) = Object.new.extend(self).ap_date(input)

    # 4 -> "4th"
    def self.ordinal(n) = Object.new.extend(self).ordinal(n)

    # 280000 -> "280,000"
    def with_commas(n) = Yan.with_commas(n.to_i)

    # An en bloc question lists every nomination ("On the Nomination PN1479-14 and
    # PN1430-8 and ... "), a wall of text in a list row. Keeps the first `keep` numbers
    # and counts the rest: "On the Nomination PN1479-14 and PN1430-8 and PN1273-2
    # and 40 more nominations". Any other text is returned as is; the vote page
    # still shows the full question.
    NOMINATION_RUN = /PN\d[\w-]*(?: and PN\d[\w-]*)+/

    def clip_nominations(text, keep = 3)
      text = text.to_s
      run = text[NOMINATION_RUN]
      return text unless run

      numbers = run.split(" and ")
      return text if numbers.size <= keep + 1

      more = numbers.size - keep
      text.sub(run, "#{numbers.first(keep).join(" and ")} and #{more} more nominations")
    end

    def ordinal(n)
      n = n.to_i
      suffix = (11..13).cover?(n % 100) ? "th" : { 1 => "st", 2 => "nd", 3 => "rd" }.fetch(n % 10, "th")
      "#{n}#{suffix}"
    end
  end
end

Liquid::Template.register_filter(Yan::Filters)
