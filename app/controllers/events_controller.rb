class EventsController < ApplicationController
  # The wire had this address before it was the first screen.
  def index
    redirect_to root_path(request.query_parameters.slice(:source_id))
  end

  def show
    @event = Event.shown.find(params[:id])
    @deliveries = @event.deliveries.includes(:attempts, :last_attempt, :resent_by, :dismissed_by, connection: %i[ source destination ]).order(:id)
  end
end
