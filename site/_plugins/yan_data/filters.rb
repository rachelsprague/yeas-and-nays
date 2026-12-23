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

    def ordinal(n)
      n = n.to_i
      suffix = (11..13).cover?(n % 100) ? "th" : { 1 => "st", 2 => "nd", 3 => "rd" }.fetch(n % 10, "th")
      "#{n}#{suffix}"
    end
  end
end

Liquid::Template.register_filter(Yan::Filters)
