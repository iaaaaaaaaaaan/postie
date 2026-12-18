# An event in a few words: what its sender calls it, or else its first two values, and one more value to tell it
# from its neighbors.
class Event::Summary
  UNTELLING = %r{\Ahttps?:|\A\h{20,}\z|\A\d{4}-\d\d-\d\dT}i

  def initialize(headers, body)
    @headers = headers.transform_keys(&:downcase)
    @body = JSON.parse(body, allow_duplicate_key: true) if body
  end

  def title
    @title ||= github || type || first_values || "event"
  end

  def detail
    return unless @body.is_a?(Hash)

    nested = @body.values.first(12).grep(Hash)
    [ @body, *nested ].lazy.flat_map { it.values.first(12) }.find { telling?(it) }
  end

  private
    def github
      kind = text(@headers["x-github-event"])

      [ kind, (text(@body["action"]) if @body.is_a?(Hash)) ].compact.join(" · ") if kind
    end

    def type
      text(@body["type"]) if @body.is_a?(Hash)
    end

    def first_values
      values = enum_for(:each_value, @body).first(2) unless @body.nil?
      values&.map { |path, value| [ path&.truncate(40), value.to_s.truncate(18) ].compact_blank.join(" ") }&.join(" · ").presence
    end

    def each_value(value, path = nil, &)
      case value
      when Hash then value.each { |key, inner| each_value(inner, [ path, key ].compact.join("."), &) }
      when Array then value.each_with_index { |inner, index| each_value(inner, [ path, index ].compact.join("."), &) }
      else yield path, value.nil? ? "null" : value
      end
    end

    def text(value)
      value.truncate(80) if value.is_a?(String) && value.present?
    end

    def telling?(value)
      value.is_a?(String) && value.present? && value.size <= 40 && !value.match?(UNTELLING) && !title.downcase.include?(value.downcase)
    end
end
