# What the wire says about a delivery.
module Delivery::Wired
  extend ActiveSupport::Concern

  # The loudest first.
  STATES = %i[ failed retrying paused queued delivered skipped ]

  included do
    has_one :last_attempt, -> {
      select("DISTINCT ON (delivery_id) id, delivery_id, sent_at, duration, response_code, left(response_body, 100) AS response_body, error")
        .order(:delivery_id, id: :desc)
    }, class_name: "Attempt"

    scope :retrying, -> { waiting.where(Attempt.where("attempts.delivery_id = deliveries.id").arel.exists) }
    scope :in_trouble, -> { failed.or(retrying) }

    # Only the ID of the event says which page this is. A burst has many events, and each can be large.
    after_update_commit -> { OpenPages.refresh(:wire, Event.new(id: event_id)) }
  end

  def state
    if !pending?
      status.to_sym
    elsif connection.paused?
      :paused
    else
      last_attempt ? :retrying : :queued
    end
  end
end
