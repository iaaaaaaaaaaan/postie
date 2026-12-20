# The headers of a mail, undecoded. postie reads only the first part of very long ones.
class InboundMail::Head
  LONGEST = 64 * 1024 # bytes

  def initialize(source)
    @source = source.byteslice(0, LONGEST)
  end

  # The values of these headers, one after another. The names are in lower case.
  def values(*names)
    lines.filter_map { |name, value| value if names.include?(name) }
  end

  # Each header with what the block makes of its value. A name can come more than once.
  def to_h
    lines.group_by(&:first).transform_values { |fields| fields.map { |_, value| yield value }.join(", ") }
  end

  def to_s
    @source
  end

  private
    def lines
      @lines ||= @source.gsub(/\r?\n[ \t]+/, " ").scan(/^([!-9;-~]+)[ \t]*:(.*)$/).map { |name, value| [ name.downcase.force_encoding(Encoding::UTF_8), value.strip ] }
    end
end
