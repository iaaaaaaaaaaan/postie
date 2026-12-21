# A part of a mail that has no parts in it: a text that a person reads, or a file.
class InboundMail::Leaf
  def initialize(part, body, shown:)
    @part, @body, @shown = part, body, shown
  end

  # One that says multipart, and has no boundary, is a text.
  def type
    @part.multipart? ? "text/plain" : @part.mime_type || "text/plain"
  end

  def name
    @name ||= InboundMail::Text.header(name_in(:content_disposition) || name_in(:content_type) || "").squish
  end

  # A text can have a name too, and is then a file only where a mail program does not show it:
  # https://www.rfc-editor.org/rfc/rfc8621#section-4.1.4
  def file?
    name.present? && (attached? || !@shown) || [ "text/plain", "text/html" ].exclude?(type)
  end

  # As they were before the encoding for the way. The gem takes a minute for the name of one that is full of odd charsets.
  def bytes(source = @body)
    case @part[:content_transfer_encoding]&.unparsed_value.to_s[/[\w-]+/]&.downcase
    when "base64" then source.unpack1("m")
    when "quoted-printable" then source.unpack1("M")
    when "uuencode", "x-uuencode", "x-uue" then source.sub(/\Abegin \d+ [^\n]*\n/, "").unpack1("u")
    else source
    end
  end

  # The text of so many bytes of the part.
  def text(size)
    InboundMail::Text.utf8(bytes(@body.byteslice(0, size)), @part.charset).encode(universal_newline: true).delete_prefix("\u{FEFF}")
  end

  private
    def attached?
      field = @part[:content_disposition]
      field.respond_to?(:disposition_type) && field.disposition_type.casecmp?("attachment")
    end

    def name_in(field)
      @part[field].filename if @part[field].respond_to?(:filename)
    end
end
