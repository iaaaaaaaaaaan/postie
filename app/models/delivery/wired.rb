# What the wire says about a delivery.
module Delivery::Wired
  extend ActiveSupport::Concern

  # The loudest first.
  STATES = %i[ failed retrying paused queued delivered dismissed skipped ]

  included do
    has_one :last_attempt, -> {
      select(:id, :delivery_id, :sent_at, :duration, :response_code, "substr(response_body, 1, 100) AS response_body", :error)
        .where("attempts.id = (SELECT max(id) FROM attempts tries WHERE tries.delivery_id = attempts.delivery_id)")
    }, class_name: "Attempt"

    scope :retrying, -> {
      waiting.where(Attempt.where("attempts.delivery_id = deliveries.id AND (deliveries.resent_at IS NULL OR attempts.sent_at >= deliveries.resent_at)").arel.exists)
        .where(Connection.where("connections.id = deliveries.connection_id AND connections.destination_id = deliveries.destination_id").arel.exists)
    }
    scope :in_trouble, -> { failed.or(retrying) }

    # Only the ID of the event says which page this is. The event itself can be large.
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

  # Since it waits, at the place that it goes to. The tries before a person sent it again are over, and so are those before
  # somebody moved its connection.
  def tried?
    last_attempt.present? && !moved? && (resent_at.nil? || last_attempt.sent_at >= resent_at)
  end
end
