# Sends one event through a transform, saved or not, to a destination, and tells what it answered.
class Destinations::TestsController < ApplicationController
  def create
    destination = Destination.find(params[:destination_id])
    event = Event.find(params[:event_id])
    transform = Transform.parse(params[:transform])

    result = TestDelivery.new(destination:, event:, transform:).deliver do
      let_other_requests_run unless event.large?
    end

    render json: result.to_h
  end
end
