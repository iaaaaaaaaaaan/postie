class EventsController < ApplicationController
  # The link in a message leads here for longer than postie keeps the event.
  rescue_from(ActiveRecord::RecordNotFound) { render :gone, status: :not_found, formats: :html }

  # The wire had this address before it was the first screen.
  def index
    redirect_to root_path(request.query_parameters.slice(:source_id))
  end

  def show
    @event = Event.shown.includes(:source, deliveries: [ :last_attempt, :resent_by, :dismissed_by, :destination, attempts: :destination, cause: %i[ destination connection ], connection: %i[ source destination ] ]).find(params[:id])
    raise ActiveRecord::RecordNotFound unless @event.source # deleted since, and its events with it
  end
end
