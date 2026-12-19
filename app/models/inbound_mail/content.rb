# What a mail says, as the JSON of its event.
#
#   from, from_name        who it says that it is from, which anyone can write
#   to, cc, reply_to       addresses, with commas between them
#   date                   when it says that it was sent
#   subject, text, html    html is null without HTML. A mail with only HTML has a text that postie makes from it.
#   attachments            the name, the type and the size of each file. postie does not keep the files.
class InboundMail::Content
  MOST_PARTS = 500
  DEEPEST = 20 # parts inside each other
  MOST_HTML = 128.kilobytes # that postie makes text from, because that can take it a second

  TooManyParts = Class.new(StandardError)

  class << self
    # A text that does not say how it is written is in UTF-8, or in what Windows calls Latin.
    def utf8(text)
      # A copy of the bytes, because unpack("M"), which the gem decodes with, calls each of its strings ASCII.
      text = text.to_s.unpack1("a*").force_encoding(text.to_s.encoding)
      text.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text.force_encoding(Encoding::WINDOWS_1252) unless text.valid_encoding?

      text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
    end

    # As a person reads it. The gem reads only the start of an id that breaks the rules, and two ids can start the same.
    def value_of(field)
      field.name == "Message-ID" ? field.unparsed_value : field.decoded
    rescue StandardError
      field.unparsed_value
    end
  end

  # The content, or nil with a fault that says why postie does not read it.
  attr_reader :json, :fault

  # Everything that goes into the content goes through clean.
  def initialize(raw, clean:)
    @mail, @clean, @parts = Mail.new(raw), clean, 0
    json = JSON.generate(fields)

    if json.bytesize > InboundMail::MAX_SIZE
      @fault = "The text of the mail is over the limit of #{InboundMail::MAX_SIZE / 1.megabyte} MiB."
    else
      @json = json
    end
  rescue TooManyParts
    @fault = "The mail has more than #{MOST_PARTS} parts, or more than #{DEEPEST} inside each other."
  rescue StandardError => error
    Rails.logger.error "postie could not read a mail: #{error.class}"
    @fault = "postie cannot read this mail."
  end

  private
    def fields
      leaves = leaves_of(@mail)
      texts, others = leaves.partition { !it.attachment? && type_of(it) == "text/plain" }
      htmls, files = others.partition { !it.attachment? && type_of(it) == "text/html" }
      html = text_in(htmls).presence

      {
        from: list(:from), from_name: name_of_sender, to: list(:to), cc: list(:cc), reply_to: list(:reply_to), date:,
        subject:, text: text_in(texts).presence || @clean.call(text_of(html)), html:,
        attachments: files.map { { name: @clean.call(it.filename).presence, type: type_of(it), size: bytes_of(it).bytesize } }
      }
    end

    def subject
      field = @mail[:subject]
      field ? @clean.call(InboundMail::Content.value_of(field)).squish : ""
    end

    # The parts that have no parts. The gem takes seconds for many, so this counts them first.
    def leaves_of(part, depth = 0)
      return [ part ] unless part.multipart? && part.boundary

      @parts += part.raw_source.scan("--#{part.boundary}").size
      raise TooManyParts if @parts > MOST_PARTS || depth == DEEPEST

      part.parts.flat_map { leaves_of(it, depth + 1) }
    end

    def type_of(part)
      part.multipart? ? "text/plain" : part.mime_type || "text/plain"
    end

    def text_in(parts)
      parts.map { @clean.call(decoded(it)).delete_prefix("\u{FEFF}").gsub(/\r\n?/, "\n").strip }.compact_blank.join("\n\n")
    end

    def text_of(html)
      return "" unless html

      document = Loofah.html4_document(html.byteslice(0, MOST_HTML).scrub(""))
      document.css("head, script, style").remove
      document.xpath("//text()[not(ancestor::pre)]").each { it.content = it.content.gsub(/[[:space:]]+/, " ") }
      document.to_text(encode_special_chars: false).gsub(/^ (?! )| $/, "").strip
    end

    # Many say ASCII, or nothing, and send UTF-8 or Latin. The gem puts a question mark for what it does not expect.
    def decoded(part)
      part.charset.to_s.match?(/\A(us-ascii|utf-?8)?\z/i) ? bytes_of(part) : part.decoded
    rescue Mail::UnknownEncodingType, EncodingError
      part.body.raw_source
    end

    def bytes_of(part)
      part.body.decoded
    rescue Mail::UnknownEncodingType
      part.body.raw_source
    end

    # What a sender wrote instead of an address stays as it is.
    def list(name)
      return unless field = @mail[name]

      @clean.call(addresses(field).map(&:address).join(", ").presence || InboundMail::Content.value_of(field)).presence
    end

    def name_of_sender
      name = @mail[:from] && addresses(@mail[:from]).first&.display_name
      @clean.call(name).presence if name
    end

    def addresses(field)
      field.respond_to?(:addrs) ? field.addrs : []
    end

    def date
      @mail.date&.to_time&.utc&.iso8601
    rescue ArgumentError
      nil
    end
end
