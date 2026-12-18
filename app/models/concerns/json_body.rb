# A body that has to be JSON in UTF-8.
module JsonBody
  DEEPEST = 90 # levels, because Ruby writes no more than 100, and the editor and a transform put some around the body

  # An event from before this limit can be deeper, and is still read.
  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  def json?
    body.valid_encoding? && (payload(max_nesting: DEEPEST); true)
  rescue JSON::ParserError
    false
  end

  def too_deep?
    payload(max_nesting: DEEPEST) && false
  rescue JSON::NestingError
    true
  rescue JSON::ParserError
    false
  end
end
