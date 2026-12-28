class RefusedRequest < ApplicationRecord
  KEPT = 200
  KEPT_FOR = 7.days
  SMALL = Webhook::MAX_BODY_SIZE / KEPT

  belongs_to :source
  delegate :project, to: :source, allow_nil: true

  after_create_commit -> { OpenPages.refresh { project } }

  scope :unchecked, -> { where(status: 503, check_of: nil) }
  scope :passing, -> { where(passes: true).or(unchecked) } # Letting it in tells whether an unchecked one passes.
  scope :unsigned, -> { where(status: 401, check_of: nil) }
  scope :newest_first, -> { order(id: :desc) }
  scope :without_bodies, -> { select(column_names - %w[ body ]) }
  scope :with_start_of_body, -> { without_bodies.select(start_of_body.as("body")) }
  scope :small, -> { where(size: ..SMALL) }
  scope :large, -> { where.not(size: ..SMALL) }

  def self.start_of_body
    Arel::Nodes::NamedFunction.new("substr", [ arel_table[:body], 1, SMALL ])
  end

  def self.expire
    where(created_at: ...KEPT_FOR.ago).delete_in_batches
  end

  def unchecked?
    status == 503
  end

  def large?
    size > SMALL
  end

  def webhook
    text = body.dup.force_encoding(Encoding::UTF_8) if body

    Webhook.new(
      request_method:, query_string:, headers:, body: text, size:, received_at: created_at, old_url_id:
    )
  end
end
