# Part of _plugins/yan_data.rb (which loads every part): CRS summary HTML: allowed tags and blank checks.

module Yan
  # The tags src/yan/export/summary_html.py keeps, always bare (no attributes).
  SUMMARY_TAGS = %w[p ul ol li strong em b i br sub sup].freeze
  SUMMARY_TOKEN = %r{</?(?:#{SUMMARY_TAGS.join("|")})>|[<>]}

  # The vote page inserts a CRS summary as HTML. The pipeline's update job
  # already reduced it to SUMMARY_TAGS, but that job runs third-party code, so
  # the site build checks again: those bare tags pass, and any other < or >
  # is escaped, so nothing else in the data can become markup. Tags are also
  # balanced, so none reaches past the summary: a closing tag closes the tags
  # opened since its own (as a browser does), one with nothing to close is
  # escaped, and tags left open are closed at the end. Not a string, or not
  # valid UTF-8 (which would stop the build): no text.
  def self.summary_html(html)
    return nil unless html.is_a?(String) && html.valid_encoding?

    open = []
    out = html.gsub(SUMMARY_TOKEN) do |t|
      if (tag = t[%r{\A</(\w+)>\z}, 1])
        next "&lt;/#{tag}&gt;" unless (i = open.rindex(tag))

        open.slice!(i..).reverse.map { |o| "</#{o}>" }.join
      elsif (tag = t[/\A<(\w+)>\z/, 1])
        open << tag unless tag == "br"
        t
      else
        { "<" => "&lt;", ">" => "&gt;" }.fetch(t)
      end
    end
    out + open.reverse.map { |o| "</#{o}>" }.join
  end

  # Text that shows nothing: whitespace, NUL, every Unicode format character
  # (\p{Cf}: soft hyphen, zero-width space, non-joiner and joiner, the
  # direction marks, word joiner, the invisible operators U+2061 to U+2064,
  # the Mongolian vowel separator, byte order mark and the like), the
  # combining grapheme joiner and the variation selectors. The rule is the
  # category, so a character Unicode adds to it later needs no change here;
  # the two outside it are listed. A character that is only invisible by
  # context (a Hangul filler, say) is not included. A few format characters
  # do show (the Arabic number signs, U+0600 to U+0605); alone they are
  # no summary either.
  BLANK_CHAR = /[[:space:]\0\p{Cf}\u034F\uFE00-\uFE0F]/

  # The named entities that make only whitespace or nothing visible. A
  # numeric entity is blank when the character it names is (blank_entity?).
  BLANK_NAMED_ENTITY = /&(?:nbsp|ensp|emsp|thinsp|zwnj|zwj|shy|lrm|rlm);/i
  NUMERIC_ENTITY = /&#(?:(\d+)|[xX](\h+));/

  # True when html holds no text: only tags, blank characters and blank
  # entities, which reads as no summary.
  def self.blank_html?(html)
    decoded = html.gsub(NUMERIC_ENTITY) do |entity|
      code = $1 ? $1.to_i : $2.to_i(16)
      char = code.chr(Encoding::UTF_8) if code <= 0x10FFFF
      char&.valid_encoding? && char.match?(BLANK_CHAR) ? char : entity
    rescue RangeError
      entity
    end
    decoded.match?(%r{\A(?:#{BLANK_CHAR}|</?\w+>|#{BLANK_NAMED_ENTITY})*\z})
  end
end
