# What the wire says about a delivery.
module Delivery::Wired
  extend ActiveSupport::Concern

  # The loudest first.
  STATES = %i[ failed retrying paused queued delivered dismissed skipped ]

  included do
    has_one :last_attempt, -> {
      start_of_answer = "substr(response_body, 1, 100) AS response_body"

      select(:id, :delivery_id, :sent_at, :duration, :response_code, :error, start_of_answer)
        .where("attempts.id = (SELECT max(id) FROM attempts tries WHERE tries.delivery_id = attempts.delivery_id)")
    }, class_name: "Attempt"

    scope :retrying, -> { waiting.where(<<~SQL) }
      EXISTS (
        SELECT 1 FROM attempts
        WHERE attempts.delivery_id = deliveries.id
        AND (deliveries.resent_at IS NULL OR attempts.sent_at >= deliveries.resent_at)
      )
      AND EXISTS (
        SELECT 1 FROM connections
        WHERE connections.id = deliveries.connection_id
        AND connections.destination_id = deliveries.destination_id
      )
    SQL
    scope :in_trouble, -> { failed.or(retrying) }

    # Only the ID of the event says which page this is. The event itself can be large.
    after_update_commit -> { OpenPages.refresh(:wire, Event.new(id: event_id)) }
  end

  class_methods do
    # The deliveries that each destination gets next, with their place in its order, as { 12 => 1, 15 => 2 }.
    def next_in_order
      place = "row_number() OVER (PARTITION BY connections.destination_id ORDER BY deliveries.id) AS place"
      due = waiting.due.joins(:connection).select("deliveries.id", place)

      from(due, :deliveries).where("place <= ?", Destination::PLACES).pluck(:id, :place).to_h
    end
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

  # Since it waits, at the place that it goes to. The tries before a person sent it again are over, and so are those
  # before somebody moved its connection. A page reads the last try after the delivery, so that one can be newer than
  # what the delivery waits for.
  def tried?
    last_attempt.present? && !moved? && last_attempt.sent_at.between?(resent_at || created_at, next_attempt_at)
  end
end
