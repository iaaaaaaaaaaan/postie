# An event in a few words: what its sender calls it, or else its first two values, and one more value to tell it
# from its neighbors.
class Event::Summary
  UNTELLING = %r{\Ahttps?:|\A\h{20,}\z|\A\d{4}-\d\d-\d\dT}i

  def initialize(name, body, kind: nil)
    @name = name
    @kind = kind
    @body = JSON.parse(body, allow_duplicate_key: true) if body
  end

  def title
    @title ||= @name&.truncate(80) || type || text || first_values || "event"
  end

  def detail
    return unless @body.is_a?(Hash)
    return first_line if @kind == Source::Kind::MAIL.key

    body = @kind == Source::Kind::WATCHED.key ? @body.except("id") : @body # An item of a watched URL begins with it.
    nested = body.values.first(12).grep(Hash)
    [ body, *nested ].lazy.flat_map { it.values.first(12) }.find { telling?(it) }
  end

  private
    def type
      @body["type"].truncate(80) if @body.is_a?(Hash) && @body["type"].is_a?(String) && @body["type"].present?
    end

    def text
      @body.truncate(80) if @body.is_a?(String) && @body.present?
    end

    def first_values
      values = enum_for(:each_value, @body).first(2) unless @body.nil?
      values&.map { |path, value| [ path&.truncate(40), value.to_s.truncate(18) ].compact_blank.join(" ") }&.join(" · ").presence
    end

    # What a mail says besides its subject and its sender, which are its name.
    def first_line
      @body["text"].to_s.lines.lazy.map(&:squish).find { it.present? && !title.downcase.include?(it.downcase) }&.truncate(80)
    end

    def each_value(value, path = nil, &)
      case value
      when Hash then value.each { |key, inner| each_value(inner, [ path, key ].compact.join("."), &) }
      when Array then value.each_with_index { |inner, index| each_value(inner, [ path, index ].compact.join("."), &) }
      else yield path, value.nil? ? "null" : value
      end
    end

    def telling?(value)
      value.is_a?(String) && value.present? && value.size <= 40 && !value.match?(UNTELLING) && !title.downcase.include?(value.downcase)
    end
end
