# A body that has to be JSON in UTF-8.
module JsonBody
  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  def json?
    body.valid_encoding? && (payload; true)
  rescue JSON::ParserError
    false
  end
end
