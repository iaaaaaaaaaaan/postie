# What the wire says about a delivery.
module Delivery::Wired
  extend ActiveSupport::Concern

  # The loudest first.
  STATES = %i[ failed retrying paused queued delivered dismissed skipped ]

  included do
    has_one :last_attempt, -> {
      select("DISTINCT ON (delivery_id) id, delivery_id, sent_at, duration, response_code, left(response_body, 100) AS response_body, error")
        .order(:delivery_id, id: :desc)
    }, class_name: "Attempt"

    scope :retrying, -> { waiting.where(Attempt.where("attempts.delivery_id = deliveries.id AND (deliveries.resent_at IS NULL OR attempts.sent_at >= deliveries.resent_at)").arel.exists) }

    # Those that a person still has to decide about, as older ones from before postie kept causes are over.
    scope :undecided, -> { failed.where.not(cause_id: nil) }
    scope :in_trouble, -> { undecided.or(retrying) }

    # Only the ID of the event says which page this is. A burst has many events, and each can be large.
    after_update_commit -> { OpenPages.refresh(:wire, Event.new(id: event_id)) }
  end

  def state
    if !pending?
      status.to_sym
    elsif connection.paused?
      :paused
    else
      tried? ? :retrying : :queued
    end
  end

  # Since it waits. The tries before a person sent it again are over.
  def tried?
    last_attempt.present? && (resent_at.nil? || last_attempt.sent_at >= resent_at)
  end
end
