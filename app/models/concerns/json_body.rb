# A body that has to be JSON in UTF-8.
module JsonBody
  # Every other request waits while JSON.parse runs, since no other thread of Ruby does. The time for a number grows with the square
  # of its digits: 10 million take more than 10 seconds.
  LONGEST_NUMBER = 1_000
  MOST_LISTS = 1_000_000

  LONG_NUMBER = /(?<![\d.])\d{#{LONGEST_NUMBER + 1}}/ # Digits behind a point take no time.
  STRING = /"(?:[^"\\]++|\\.)*+(?:"|\z)/m

  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  def json?
    body.valid_encoding? && !excess && (payload; true)
  rescue JSON::ParserError
    false
  end

  # What the body has too much of to be parsed, in words, or nil. A string can be as long as it likes, and can have anything in it.
  def excess
    return unless too_many_lists?(body) || body.tr("1-9", "0").include?("0" * (LONGEST_NUMBER + 1))

    outside_strings = body.gsub(STRING, "")
    if too_many_lists?(outside_strings)
      "more than #{MOST_LISTS.to_fs(:delimited)} lists and objects"
    elsif outside_strings.match?(LONG_NUMBER)
      "a number of more than #{LONGEST_NUMBER.to_fs(:delimited)} digits"
    end
  end

  private
    def too_many_lists?(text)
      text.count("[{") > MOST_LISTS
    end
end
