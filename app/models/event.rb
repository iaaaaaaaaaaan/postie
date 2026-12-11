class Event < ApplicationRecord
  belongs_to :source

  validate :body_is_json

  scope :newest_first, -> { order(id: :desc) }
  scope :previews, -> { select(:id, :source_id, :created_at, "left(body, 200) AS preview").includes(:source) }

  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  private
    def body_is_json
      body.valid_encoding? ? payload : errors.add(:body, "must be UTF-8")
    rescue JSON::ParserError
      errors.add(:body, "must be JSON")
    end
end
