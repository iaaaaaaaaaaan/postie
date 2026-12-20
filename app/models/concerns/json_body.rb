# A body that has to be JSON in UTF-8.
module JsonBody
  DEEPEST = 90 # levels, because Ruby writes no more than 100, and the editor and a transform put some around the body

  # Every other request waits while JSON.parse runs, since no other thread of Ruby does. The time for a number grows with
  # the square of its digits, so 10 million take more than 10 seconds, and 3 million lists take more than a second.
  # Brackets in strings count too: only a look at each string would tell, and that can take longer than the parse.
  LONGEST_NUMBER = 1_000 # digits
  MOST_LISTS = 1_000_000 # [ and {

  LONG_DIGITS = "0" * (LONGEST_NUMBER + 1)

  # An event from before these limits can be over them, and is still read.
  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  # A long number becomes text that is JSON only in a string, where digits take no time.
  def json?
    body.valid_encoding? && !too_many_lists? && (parse(with_long_digits_as("0000x")); true)
  rescue JSON::ParserError
    false
  end

  # Which limit keeps a body that is not json? out, in words, or nil when it is no JSON at all.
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

    # postie writes the JSON of a form and of a text itself, with their brackets in strings.
    def too_many_lists?
      read_as.in?(%w[ json payload ]) && body.count("[{") > MOST_LISTS
    end

    # Each run of more digits than a number may have, with the text in its place. A regular expression would try again at
    # each digit of a run, and tr takes longer for characters of more than a byte.
    def with_long_digits_as(text)
      digits = body.b.tr("1-9", "0")
      json, from = +"", 0

      while (long = digits.byteindex(LONG_DIGITS, from))
        json << body.byteslice(from...long) << text
        from = long + LONG_DIGITS.bytesize
      end
      json << body.byteslice(from..)
    end
end
