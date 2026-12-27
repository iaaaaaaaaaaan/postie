# The texts in a webhook, as far as postie reads them. A body can have 25 MiB, and its sender waits for an answer.
module Webhook::Excerpt
  LONGEST = 10_000

  NULL = "\0" # PostgreSQL stores none.
  DIRECTION_MARKS = "\u202a-\u202e\u2066-\u2069" # One of them turns around whatever stands after it.

  private
    def start_of(text)
      text.first(LONGEST)
    end

    def first_line(text)
      start_of(text)[/\S[^\r\n]*/]&.rstrip if text.is_a?(String)
    end

    def one_line(text, most: 255)
      start_of(text).delete(NULL + DIRECTION_MARKS).squish.truncate(most).presence if text.is_a?(String)
    end
end
