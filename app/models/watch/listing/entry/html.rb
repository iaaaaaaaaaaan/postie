require "strscan"

# Text that a feed marks as HTML, as plain text with a line for each block. postie makes no tree of it: a parser opens an
# unclosed <b> again in each paragraph, so that a few KB become a gigabyte. This goes over each character once.
class Watch::Listing::Entry::Html
  UNSEEN = %w[ script style ]
  BLANK_LINES = /\n\s{0,1000}\n\s{0,1000}\n/ # Without a limit, a regular expression takes 100 bytes for each character of a run.

  def initialize(source)
    @source = source
  end

  def to_s
    Nokogiri::HTML5.fragment(without_tags).text.gsub(BLANK_LINES, "\n\n")
  end

  private
    # The entities stay, and a < that begins no tag becomes one.
    def without_tags
      text, html = +"", StringScanner.new(@source)

      while passage = html.scan_until(/</)
        text << passage.chop

        if html.skip(/!--/)
          pass html, /-->/
        elsif name = html.scan(%r{/?[a-z][^\s/>]{0,50}}i)&.downcase
          text << "\n" if name.delete_prefix("/").in?(Loofah::Elements::LINEBREAKERS)
          pass_rest_of_tag html
          pass(html, %r{</#{name}}i) && pass(html, />/) if name.in?(UNSEEN)
        elsif html.skip(%r{[!?/]})
          pass html, />/
        else
          text << "&lt;"
        end
      end

      text << html.rest
    end

    # A > in the quotes of an attribute does not end its tag.
    def pass_rest_of_tag(html)
      while pass(html, />|=\s?["']/) && html.matched != ">"
        pass html, html.matched.end_with?("'") ? /'/ : /"/
      end
    end

    # What never ends goes on to the end.
    def pass(html, ending)
      return true if html.skip_until(ending)

      html.terminate
      false
    end
end
