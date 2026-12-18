class Attempt < ApplicationRecord
  KEPT = 12
  BODY_LIMIT = 16.kilobytes
  LINE_LIMIT = 2.kilobytes

  belongs_to :delivery

  normalizes :request_body, :response_body, with: ->(body) { body.truncate_bytes(BODY_LIMIT, omission: "\n[postie kept only the first #{BODY_LIMIT / 1.kilobyte} KB.]") }
  normalizes :request_line, with: ->(line) { line.truncate_bytes(LINE_LIMIT) }
  normalizes :request_headers, with: ->(headers) { headers.transform_values { it.truncate_bytes(LINE_LIMIT) } }

  def answer
    [ response_code, response_body, error ]
  end
end
