class EventsController < ApplicationController
  OF_DELIVERIES = [
    :last_attempt,
    :resent_by,
    :dismissed_by,
    :destination,
    attempts: :destination,
    cause: %i[ destination connection ],
    connection: %i[ source destination ]
  ]

  # The link in a message leads here for longer than postie keeps the event.
  rescue_from(ActiveRecord::RecordNotFound) { render :gone, status: :not_found, formats: :html }

  def show
    @event = Current.project.events.shown.includes(:source, deliveries: OF_DELIVERIES).find(params[:id])
    raise ActiveRecord::RecordNotFound unless @event.source # deleted since, and its events with it
  end
end
