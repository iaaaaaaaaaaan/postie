# An event in a few words: what happened, and one detail that tells it from its neighbors.
class Event::Summary
  UNTELLING = %r{\Ahttps?:|\A\h{20,}\z|\A\d{4}-\d\d-\d\dT}i
  LONGEST_TITLE = 80
  LONGEST_DETAIL = 40
  MOST_VALUES = 12

  def initialize(name, body)
    @name = name
    @body = JSON.parse(body, allow_duplicate_key: true) if body
  end

  def title
    @title ||= @name&.truncate(LONGEST_TITLE) || type || text || first_values || "event"
  end

  def detail
    if @body.is_a?(Hash)
      titled_detail || short_detail
    end
  end

  private
    def type
      type = @body["type"] if @body.is_a?(Hash)
      type.truncate(LONGEST_TITLE) if type.is_a?(String) && type.present?
    end

    def text
      @body.truncate(LONGEST_TITLE) if @body.is_a?(String) && @body.present?
    end

    def first_values
      unless @body.nil?
        values = enum_for(:each_value, @body).first(2)
        values.map { |path, value| in_words(path, value) }.join(" · ").presence
      end
    end

    def each_value(value, path = nil, &)
      case value
      when Hash
        value.each { |key, inner| each_value(inner, [ path, key ].compact.join("."), &) }
      when Array
        value.each_with_index { |inner, index| each_value(inner, [ path, index ].compact.join("."), &) }
      else
        yield path, value.nil? ? "null" : value
      end
    end

    def in_words(path, value)
      [ path&.truncate(40), value.to_s.truncate(18) ].compact_blank.join(" ")
    end

    def titled_detail
      titles = parts.map { |part| part["title"] }.grep(String)
      titles.find { |title| telling?(title) }&.truncate(LONGEST_DETAIL)
    end

    def short_detail
      parts.lazy.flat_map { |part| short_texts(part) }.find { |text| telling?(text) }
    end

    # GitHub calls a workflow that failed completed, so the name of an event says more than its action.
    def parts
      [ @body.except("action"), *@body.values.first(MOST_VALUES).grep(Hash) ]
    end

    def short_texts(part)
      values = part.reject { |key, _| key.end_with?("node_id") }.values.first(MOST_VALUES)
      values.grep(String).select { |text| text.size <= LONGEST_DETAIL }
    end

    def telling?(text)
      text.present? && !text.match?(UNTELLING) && !title.downcase.include?(text.downcase)
    end
end
