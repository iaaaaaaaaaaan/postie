# The request that postie would send for one event, with a transform, saved or not. The page runs the flow by itself, but it
# cannot sign a request, and does not know who a mail is from.
class Destinations::PreviewsController < ApplicationController
  def create
    destination = Destination.find(params[:destination_id])
    event = Event.find(params[:event_id])

    render json: destination.preview_event(event, params[:transform])
  end
end
