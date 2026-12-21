# A body that has to be JSON in UTF-8.
#
# Whatever postie decides about a body before its parse must never disagree with the parse of the body itself, or postie
# takes a body that it cannot read. So the body itself is parsed, and before that only a copy whose parse cannot disagree:
# the body with each run of more than LONGEST_NUMBER digits cut short. The run keeps its first 4 digits, so that a \u in
# a string keeps its own, and the rest becomes text. That text is JSON in a string, as the digits were, and 1000 is JSON
# in a number too, so the copy with 1000 parses exactly when the body does. The copy with 0000x parses exactly when the
# body does and has no number of more than LONGEST_NUMBER digits. test/models/json_body_test.rb checks this on random bodies.
module JsonBody
  DEEPEST = 90 # levels, because Ruby writes no more than 100, and the editor and a transform put some around the body

  # Every other request waits while JSON.parse runs, since no other thread of Ruby does. The time for a number grows with
  # the square of its digits, so 10 million take more than 10 seconds, and 3 million lists take more than a second.
  LONGEST_NUMBER = 1_000 # digits
  MOST_LISTS = 1_000_000 # [ and {

  LONG_DIGITS = "0" * (LONGEST_NUMBER + 1)
  KEPT_DIGITS = 4 # of a long run: a \u ends within them

  # An event from before these limits can be over them, and is still read.
  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  # JSON within DEEPEST levels, without a number of more than LONGEST_NUMBER digits.
  def json?
    body.valid_encoding? && checked_payload.then { true }
  rescue JSON::ParserError
    false
  end

  # The payload of a body in UTF-8, from the parse that tells whether it is json?, or JSON::ParserError when it is not.
  # The parse of a large body takes a while, and several times its size.
  def checked_payload
    copy = with_long_digits_as("0000x")
    payload = parse(copy)
    copy.equal?(body) ? payload : parse(body)
  end

  # A body that a sender wrote. Brackets in strings count too: only a look at each string would tell, and that can take
  # longer than the parse.
  def too_many_lists?
    body.count("[{") > MOST_LISTS
  end

  # Why a body that a sender wrote is not json?, in words, or nil when it is no JSON at all.
  def excess
    return unless body.valid_encoding?
    return "The JSON has more than #{MOST_LISTS.to_fs(:delimited)} [ and {, which is more than postie reads." if too_many_lists?

    parse(with_long_digits_as("1000"))
    "The JSON has a number of more than #{LONGEST_NUMBER.to_fs(:delimited)} digits, which is more than postie reads."
  rescue JSON::NestingError
    "The JSON has more than #{DEEPEST} levels inside each other, which is all that postie reads."
  rescue JSON::ParserError
    nil
  end

  private
    def parse(json)
      JSON.parse(json, allow_duplicate_key: true, max_nesting: DEEPEST)
    end

    # The body itself when it has no long run of digits. A search for LONG_DIGITS finds a run in parts, and a part that
    # starts where the last one ended is of the same run. tr takes longer for characters of more than a byte, and a regular
    # expression would try again at each digit of a run.
    def with_long_digits_as(text)
      digits = body.b.tr("1-9", "0")
      long = digits.byteindex(LONG_DIGITS) or return body

      json, from = +"", 0
      while long
        json << body.byteslice(from...long + KEPT_DIGITS) << text unless long == from && from.positive?
        from = long + LONG_DIGITS.bytesize
        long = digits.byteindex(LONG_DIGITS, from)
      end
      json << body.byteslice(from..)
    end
end
