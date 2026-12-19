# An entry of a feed. Whatever the format of the feed, its event has the same five fields, all of them plain text.
module Watch::Listing::Entry
  LONGEST_DATE = 100 # characters, because Ruby counts with a year of a million digits

  class << self
    # An entry without an id is told by its link and title together, because some feeds link every entry to one page.
    def item(id:, title:, link:, updated:, summary:)
      id, link, summary = [ id, link, summary ].map { it.to_s.strip.presence }
      title = one_line(title.to_s)
      identity = id || [ link, title ].compact.join(" ").presence || summary.to_s

      Watch::Item.new(identity, JSON.generate({ id: id || link, title:, link:, updated: time(updated), summary: }))
    end

    private
      # Short runs first, because squish alone takes 100 bytes for each character of a long one.
      def one_line(text)
        text.gsub(/[[:space:]]{1,1000}/, " ").squish.presence
      end

      # RSS writes a date as in mail. An event has every date in ISO 8601.
      def time(text)
        text = text.to_s.strip
        return text.presence if text.size > LONGEST_DATE

        (text.match?(/\A\d{4}-/) ? Time.iso8601(text) : Time.rfc2822(text)).utc.iso8601
      rescue ArgumentError
        text.presence
      end
  end
end
