# A request to the URL of a source that did not become an event. A person can let it in when it passes after all.
class RefusedRequest < ApplicationRecord
  KEPT = 200
  KEPT_FOR = 7.days
  SMALL = Webhook::MAX_BODY_SIZE / KEPT

  belongs_to :source

  after_create_commit -> { OpenPages.refresh(:wire) }

  scope :kept, -> { where(created_at: KEPT_FOR.ago..) }
  # Passes with the secret that its source has now.
  scope :passing, -> { where(passes: true) }
  # Those of the signature check.
  scope :unsigned, -> { where(status: 401) }
  scope :newest_first, -> { order(id: :desc) }
  # A body can be large, and a list does not show it.
  scope :without_bodies, -> { select(column_names - %w[ body ]) }
  scope :with_start_of_body, -> { without_bodies.select(start_of_body.as("body")) }
  scope :small, -> { where(size: ..SMALL) }
  scope :large, -> { where.not(size: ..SMALL) }

  def self.start_of_body
    Arel::Nodes::NamedFunction.new("substr", [ arel_table[:body], 1, SMALL ])
  end

  def self.expire
    where(created_at: ...KEPT_FOR.ago).delete_all
  end

  def large?
    size > SMALL
  end

  def webhook
    Webhook.new(request_method:, old_url_id:, query_string:, headers:, size:, received_at: created_at, body: body&.dup&.force_encoding(Encoding::UTF_8))
  end
end
