class Event < ApplicationRecord
  belongs_to :source

  validate :body_is_json

  # Valid JSON can repeat a key, but JSON.parse refuses that by default.
  def payload
    JSON.parse(body, allow_duplicate_key: true)
  end

  private
    def body_is_json
      body.valid_encoding? ? payload : errors.add(:body, "must be UTF-8")
    rescue JSON::ParserError
      errors.add(:body, "must be JSON")
    end
end
