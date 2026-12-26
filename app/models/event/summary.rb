# An event in a few words: what its sender calls it, or else its first two values, and one more value to tell it
# from its neighbors, which is a title when it has one.
class Event::Summary
  UNTELLING = %r{\Ahttps?:|\A\h{20,}\z|\A\d{4}-\d\d-\d\dT}i
  LONGEST = 40 # characters of the detail. A longer text says little, unless it is a title, which is cut.

  def initialize(name, body, item: false)
    @name = name
    @item = item
    @body = JSON.parse(body, allow_duplicate_key: true) if body
  end

  def title
    @title ||= @name&.truncate(80) || type || text || first_values || "event"
  end

  def detail
    return unless @body.is_a?(Hash)

    body = @item ? @body.except("id") : @body # An item of a watched URL begins with it.
    parts = [ body, *body.values.first(12).grep(Hash) ]
    title_in(parts) || parts.lazy.flat_map { short_texts(it) }.find { telling?(it) }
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

    def each_value(value, path = nil, &)
      case value
      when Hash then value.each { |key, inner| each_value(inner, [ path, key ].compact.join("."), &) }
      when Array then value.each_with_index { |inner, index| each_value(inner, [ path, index ].compact.join("."), &) }
      else yield path, value.nil? ? "null" : value
      end
    end

    def title_in(parts)
      parts.map { it["title"] }.grep(String).find { telling?(it.first(LONGEST)) }&.truncate(LONGEST, separator: " ")
    end

    # Without the node_id that GitHub gives each thing, which no person knows it by.
    def short_texts(part)
      part.reject { |key, _| key.end_with?("node_id") }.values.first(12).grep(String).select { it.size <= LONGEST }
    end

    def telling?(text)
      text.present? && !text.match?(UNTELLING) && !title.downcase.include?(text.downcase)
    end
end
