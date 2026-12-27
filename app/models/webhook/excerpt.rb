module Webhook::Excerpt
  LONGEST = 10_000
  NULL = "\0"
  MARKS_THAT_REVERSE_TEXT = "\u202a-\u202e\u2066-\u2069"

  private
    def start_of(text)
      text.first(LONGEST)
    end

    def first_line(text)
      start_of(text)[/\S[^\r\n]*/]&.rstrip if text.is_a?(String)
    end

    def one_line(text, most: 255)
      start_of(text).delete(NULL + MARKS_THAT_REVERSE_TEXT).squish.truncate(most).presence if text.is_a?(String)
    end
end
