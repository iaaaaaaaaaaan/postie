class EventsController < ApplicationController
  # The link in a message leads here for longer than postie keeps the event.
  rescue_from(ActiveRecord::RecordNotFound) { render :gone, status: :not_found, formats: :html }

  def show
    @event = Event.shown.includes(:source, deliveries: [ :last_attempt, :resent_by, :dismissed_by, :destination, attempts: :destination, cause: %i[ destination connection ], connection: %i[ source destination ] ]).find(params[:id])
    raise ActiveRecord::RecordNotFound unless @event.source # deleted since, and its events with it
  end
end
