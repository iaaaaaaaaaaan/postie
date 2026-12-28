class Attempt < ApplicationRecord
  KEPT = 12
  BODY_LIMIT = 16.kilobytes
  LINE_LIMIT = 2.kilobytes

  belongs_to :delivery
  belongs_to :destination, optional: true

  before_create -> { self.destination_id ||= delivery.destination_id }

  normalizes :request_body, :response_body, with: ->(body) { body.truncate_bytes(BODY_LIMIT, omission: "\n[postie kept only the first #{BODY_LIMIT / 1.kilobyte} KB.]") }
  normalizes :request_line, with: ->(line) { line.truncate_bytes(LINE_LIMIT) }
  normalizes :request_headers, with: ->(headers) { headers.transform_values { it.truncate_bytes(LINE_LIMIT) } }

  # The URL of a destination can have a key in it, and an endpoint often repeats its path, as in "Cannot POST /hooks/key".
  # An attempt that was made before they were encrypted stays readable.
  encrypts :request_line, :response_body, support_unencrypted_data: true

  # Where it went, like Delivery#destination.
  def destination
    super || Destination.gone(destination_id)
  end

  # What its answer means, or nil when that is good, or when there was none.
  def meaning
    destination.meaning(response_code, response_body).in_full if response_code
  end

  # The same without how to repair it, or why there was no answer.
  def fault_in_words
    error || destination.meaning(response_code, response_body).words
  end

  def same_answer?(other)
    [ response_code, response_body, error, destination_id ] ==
      [ other.response_code, other.response_body, other.error, other.destination_id ]
  end
end
