# What the wire says about a delivery.
module Delivery::Wired
  extend ActiveSupport::Concern

  # The loudest first.
  STATES = %i[ failed retrying queued delivered skipped ]

  included do
    has_one :last_attempt, -> {
      select("DISTINCT ON (delivery_id) id, delivery_id, sent_at, duration, response_code, left(response_body, 100) AS response_body, error")
        .order(:delivery_id, id: :desc)
    }, class_name: "Attempt"

    scope :retrying, -> { pending.where(Attempt.where("attempts.delivery_id = deliveries.id").arel.exists) }
    scope :in_trouble, -> { failed.or(retrying) }

    after_update_commit -> { OpenPages.refresh(:wire, event) }
  end

  def state
    if pending?
      last_attempt ? :retrying : :queued
    else
      status.to_sym
    end
  end
end
