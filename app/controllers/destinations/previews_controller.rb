# What a transform, saved or not, makes of events, and the request that postie would send for one of them.
# The page runs a flow of steps itself, but neither the JavaScript of a person nor the signing of a request.
class Destinations::PreviewsController < ApplicationController
  def create
    destination = Destination.find(params[:destination_id])
    events = Event.where(id: params.expect(event_ids: []).first(Source::RECENT_EVENTS)).includes(:source).fitting(Source::RECENT_BYTES).to_a

    render json: { results: destination.preview_events(events, params[:transform], open: params[:event_id].to_i) }
  end
end
