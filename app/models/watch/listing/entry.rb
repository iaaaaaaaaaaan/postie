# An entry of a feed. Whatever the format of the feed, its event has the same five fields, all of them plain text.
module Watch::Listing::Entry
  # Text that a feed marks as HTML.
  Html = Data.define(:source) do
    def to_s
      fragment = Loofah.html5_fragment(source)
      fragment.css("script, style").remove
      fragment.to_text(encode_special_chars: false)
    rescue ArgumentError # Nokogiri::HTML5 reads no tree that is too deep.
      source
    end
  end

  class << self
    # An entry without an id is told by its link and title together, because some feeds link every entry to one page.
    def item(id:, title:, link:, updated:, summary:)
      id, link = [ id, link ].map { it.to_s.strip.presence }
      identity = id || [ link, title.to_s.squish.presence ].compact.join(" ").presence || summary.to_s

      Watch::Item.new(identity) do
        { id: id || link, title: title.to_s.squish.presence, link:, updated: time(updated), summary: summary.to_s.strip.presence }
      end
    end

    private
      # RSS writes a date as in mail. An event has every date in ISO 8601.
      def time(text)
        text = text.to_s.strip
        (text.match?(/\A\d{4}-/) ? Time.iso8601(text) : Time.rfc2822(text)).utc.iso8601
      rescue ArgumentError
        text.presence
      end
  end
end
