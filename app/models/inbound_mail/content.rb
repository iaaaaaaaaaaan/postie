# What a mail says, for its event. InboundMail::Reading starts a process for it, which has little of Rails.
#
#   from, from_name        who it says that it is from, which anyone can write
#   to, cc, reply_to       addresses, with commas between them
#   date                   when it says that it was sent
#   subject, text, html    html is null without HTML. A mail with only HTML has a text that postie makes from it. Of a long
#                          text, and of long HTML, only the first part is here.
#   attachments            the name, the type and the size of each file. postie does not keep the files.
class InboundMail::Content
  MOST_PARTS = 500
  DEEPEST = 10 # parts inside each other
  LONGEST_HEADS = 128.kilobytes # of all parts together
  LONGEST_BOUNDARY = 200 # A sender that keeps to the rules has 70 at most.
  MOST_TEXT = 512.kilobytes # of the plain text, and of the HTML. With more, a transform may not be able to take the event.

  TooMuch = Class.new(StandardError)
  MANY_PARTS = "The mail has more than #{MOST_PARTS} parts, or more than #{DEEPEST} inside each other."

  # The other end of InboundMail::Reading. In: a line with the size of the head, the head and the body. Out: a line that says that it has
  # them, so that only the mail can be at fault from there on, and a line of JSON with what they say.
  def self.serve(input, output)
    input.binmode # A mail is bytes, whatever the process takes for text.
    size = input.gets.to_i
    head, body = InboundMail::Head.new(input.read(size).to_s), input.read.to_s
    output.puts "started"
    output.flush
    read = { headers: head.to_h { InboundMail::Text.header(it) }, content: nil, fault: nil, error: nil }

    begin
      read[:content] = new(head, body).to_h
    rescue TooMuch => error
      read[:fault] = error.message
    rescue StandardError => error
      read.update(fault: "postie cannot read this mail.", error: error.class.name) # Its message can quote the mail.
    end

    output.puts JSON.generate(read)
  end

  def initialize(head, body)
    @mail, @body, @parts, @heads = parse(Mail::Message, head.to_s), body, 0, 0
  end

  def to_h
    files, texts = leaves_of(@mail, @body).partition(&:file?)
    plain, html = texts.partition { it.type == "text/plain" }.map { text_in(it) }

    {
      from: list(:from), from_name: name_of_sender, to: list(:to), cc: list(:cc), reply_to: list(:reply_to), date:,
      subject: header(@mail[:subject]).squish, text: plain.presence || text_of(html), html: html.presence,
      attachments: files.map { { name: it.name.presence, type: InboundMail::Text.utf8(it.type), size: it.bytes.bytesize } }
    }
  end

  private
    # The gem raises for a date that Ruby cannot read, such as one of more than 128 characters.
    def parse(type, head)
      type.new(head)
    rescue ArgumentError
      type.new(head.gsub(/^(resent-)?date[ \t]*:.*(\r?\n[ \t].*)*/i, ""))
    end

    # The parts that have no parts. The gem reads only the headers, because it takes seconds for some bodies.
    def leaves_of(part, body, depth = 0, shown: true)
      boundary = boundary_of(part)
      return [ InboundMail::Leaf.new(part, body, shown:) ] unless boundary && body.include?("--#{boundary}")
      raise TooMuch, MANY_PARTS if depth == DEEPEST

      sections_of(body, boundary).flat_map.with_index do |section, index|
        head, inner = head_and_body(section)
        leaves_of(parse(Mail::Part, head), inner, depth + 1, shown: index.zero? || part.sub_type.casecmp?("alternative"))
      end
    end

    def boundary_of(part)
      boundary = part.boundary&.b if part.multipart?
      raise TooMuch, "The boundary between the parts of the mail is over the limit of #{LONGEST_BOUNDARY} characters." if boundary.to_s.size > LONGEST_BOUNDARY

      boundary
    end

    # What is between the boundaries: https://www.rfc-editor.org/rfc/rfc2046#section-5.1.1
    def sections_of(body, boundary)
      _, *pieces = "\n#{body}".split("\n--#{boundary}", MOST_PARTS + 2)
      raise TooMuch, MANY_PARTS if (@parts += pieces.size) > MOST_PARTS

      sections = pieces.each_with_object([]) do |piece, all|
        case piece
        when /\A--[ \t]*\r?(\n|\z)/ then break all
        when /\A[ \t]*\r?(\n|\z)/ then all << $'
        else all.last&.concat("\n--#{boundary}", piece) # The boundary of an inner part can begin like the one of the outer part.
        end
      end
      sections.map { it.delete_suffix("\r") }.grep(/\S/)
    end

    # Some parts have no headers, also without the empty line that says so.
    def head_and_body(section)
      head, body = section.split(/(?:\A|\n)[ \t]*\r?\n/, 2)
      return [ "", section ] unless head&.match?(/\A[!-9;-~]+[ \t]*:/)

      @heads += head.bytesize
      raise TooMuch, "The headers of the parts of the mail are over the limit of #{LONGEST_HEADS / 1.kilobyte} KiB." if @heads > LONGEST_HEADS

      [ head, body.to_s ]
    end

    def text_in(leaves)
      room = MOST_TEXT

      texts = leaves.map do |leaf|
        text = leaf.text(room)
        room = [ room - text.bytesize, 0 ].max
        text.strip
      end

      texts.compact_blank.join("\n\n")
    end

    # A line of HTML ends anywhere, but for what is in a <pre>.
    def text_of(html)
      html = html.gsub(%r{(<pre\b.*?(?:</pre>|\z))|[[:space:]]+}im) { $1 || " " }
      Watch::Listing::Entry::Html.new(html).to_s.tr("\u00A0", " ").gsub(/^ (?! )| $/, "").strip
    end

    def header(field)
      InboundMail::Text.header(field&.unparsed_value.to_s)
    end

    # What a sender wrote instead of an address stays as it is. The gem takes 2 ms to decode one word.
    def list(name)
      (addresses(name).map { InboundMail::Text.header(it.address(:encode).to_s) }.join(", ").presence || header(@mail[name])).presence
    end

    def name_of_sender
      header_name = addresses(:from).first&.display_name(:encode)
      InboundMail::Text.header(header_name).presence if header_name
    end

    def addresses(name)
      @mail[name].respond_to?(:addrs) ? @mail[name].addrs : []
    end

    def date
      date = @mail.date
      date.to_time.utc.iso8601 if date.is_a?(Date) # Otherwise it is what the sender wrote.
    end
end
