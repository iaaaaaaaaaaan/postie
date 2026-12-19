# Sends one event through a transform, saved or not, to a destination, and tells what it answered.
class Destinations::TestsController < ApplicationController
  def create
    destination = Destination.find(params[:destination_id])
    event = Event.find(params[:event_id])
    subscription = Subscription.find(params[:subscription_id]) if params[:subscription_id]
    result = TestDelivery.new(destination:, event:, transform: Transform.parse(params[:transform]), subscription:).deliver

    render json: result.to_h
  end
end
