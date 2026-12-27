class Attempt < ApplicationRecord
  KEPT = 12
  BODY_LIMIT = 16.kilobytes
  LINE_LIMIT = 2.kilobytes

  belongs_to :delivery
  belongs_to :destination, optional: true # only when a later try of its delivery went to another one

  normalizes :request_body, :response_body, with: ->(body) { body.truncate_bytes(BODY_LIMIT, omission: "\n[postie kept only the first #{BODY_LIMIT / 1.kilobyte} KB.]") }
  normalizes :request_line, with: ->(line) { line.truncate_bytes(LINE_LIMIT) }
  normalizes :request_headers, with: ->(headers) { headers.transform_values { it.truncate_bytes(LINE_LIMIT) } }

  # Where it went, like Delivery#destination.
  def destination
    destination_id ? super || Destination.gone(destination_id) : delivery.destination
  end

  def same_answer?(other)
    [ response_code, response_body, error, destination_id ] ==
      [ other.response_code, other.response_body, other.error, other.destination_id ]
  end

  # The request went out and no answer came, so the message can be there all the same.
  def answer_lost?
    response_code.nil? && error.to_s.match?(/did not answer in time|end of file|reset by peer|broken pipe/i)
  end
end
