# The bytes of a mail as UTF-8, without null characters, which PostgreSQL does not take. The gem loses the text in a charset that it
# does not know, and a character that a sender split over two words of a header.
module InboundMail::Text
  # What a sender means by the name of a smaller charset, as a browser reads it: https://encoding.spec.whatwg.org/#names-and-labels
  MEANT = {
    "iso88591" => "Windows-1252", "latin1" => "Windows-1252", "iso88599" => "Windows-1254", "iso885911" => "Windows-874", "tis620" => "Windows-874",
    "euckr" => "CP949", "ksc56011987" => "CP949", "gb2312" => "GB18030", "gbk" => "GB18030", "shiftjis" => "Windows-31J", "eucjp" => "CP51932",
    "iso2022jp" => "CP50221", "iso88598i" => "ISO-8859-8", "macintosh" => "macRoman", "utf16" => "UTF-16BE", "utf32" => "UTF-32BE"
  }

  # Those that Ruby knows, without the dashes that some senders leave out. Many say one of the last three and send something else.
  CHARSETS = Encoding.name_list.without("locale", "external", "filesystem", "internal").index_by { it.downcase.delete("-_") }
    .merge(MEANT).transform_values { Encoding.find(it) }.reject { |_, encoding| encoding.in?([ Encoding::UTF_8, Encoding::US_ASCII, Encoding::BINARY ]) }

  # An encoded word, and a row of them: https://www.rfc-editor.org/rfc/rfc2047
  WORD = /=\?([^?\s]+)\?([BQ])\?(.*?)\?=/mi
  WORDS = /#{WORD}(?:\s*#{WORD})*/

  class << self
    # Without a charset that Ruby knows, it is UTF-8, or what Windows calls Latin when not one character of it is UTF-8.
    def utf8(bytes, charset = nil)
      # A copy, because unpack1("M") can call its string ASCII when it is not.
      text = bytes.unpack1("a*").force_encoding(CHARSETS[charset.to_s.downcase.delete("-_ ")] || Encoding::UTF_8)
      text.force_encoding("Windows-1252") if text.encoding == Encoding::UTF_8 && !text.valid_encoding? && text.scrub("").ascii_only?

      text.encode("UTF-8", invalid: :replace, undef: :replace).delete("\0")
    rescue Encoding::ConverterNotFoundError
      utf8(bytes)
    end

    # The value of a header as a person reads it.
    def header(value)
      utf8(value).gsub(WORDS) do |row|
        row.scan(WORD).chunk_while { |(one, _), (next_one, _)| one.casecmp?(next_one) }.map { |words|
          utf8(words.map { |_, way, text| way.casecmp?("B") ? text.unpack1("m") : text.tr("_", " ").unpack1("M") }.join, words.dig(0, 0))
        }.join
      end
    end
  end
end
