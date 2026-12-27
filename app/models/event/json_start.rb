# JSON that ends in the middle, which no parser takes, with the line breaks that JSON.pretty_generate gives a whole one.
class Event::JsonStart
  STRING = /"(?:[^"\\]|\\.)*"?/m
  EMPTY = /\[\s*\]|\{\s*\}/
  TOKENS = /#{STRING}|\s+|#{EMPTY}|[\[\]{},:]/

  def initialize(json)
    @json = json
  end

  def pretty
    @depth = 0
    @json.gsub(TOKENS) { |token| pretty_token(token) }
  end

  private
    def pretty_token(token)
      case token
      when STRING
        token
      when EMPTY
        token.gsub(/\s/, "")
      when "[", "{"
        @depth += 1
        "#{token}#{line_break}"
      when "]", "}"
        @depth -= 1
        "#{line_break}#{token}"
      when ","
        ",#{line_break}"
      when ":"
        ": "
      else
        ""
      end
    end

    def line_break
      "\n#{"  " * @depth}"
    end
end
