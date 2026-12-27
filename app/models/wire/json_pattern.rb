# A pattern for PostgreSQL that finds a text in JSON, however its sender escaped it.
class Wire::JsonPattern
  SPACE = '([\s\u00a0\u202f]|\\\\[nrt]|\\\\u(00a0|202f|2028|3000))+'
  I = '(i|İ|\\\\u0130)' # PostgreSQL takes the Turkish İ for an i in ILIKE, and not in a pattern

  def initialize(text)
    @text = text
  end

  def to_s
    @text.gsub(/[^\w-]|i/i) { |sign| any_form_of(sign) }
  end

  private
    def any_form_of(sign)
      case sign
      when " "
        SPACE
      when "i", "I", "İ"
        I
      else
        "(#{forms_of(sign).uniq.join("|")})"
      end
    end

    def forms_of(sign)
      [ with_or_without_backslash(sign), code_of(sign), code_of(sign.swapcase) ]
    end

    def with_or_without_backslash(sign)
      "\\\\?" + Regexp.escape(sign)
    end

    # JSON writes the UTF-16 code of a sign, which is two numbers for an emoji.
    def code_of(sign)
      numbers = sign.encode("UTF-16BE").unpack("n*")
      numbers.map { |number| format('\\\\u%04x', number) }.join
    end
end
