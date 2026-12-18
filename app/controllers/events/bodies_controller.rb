class Events::BodiesController < ApplicationController
  def show
    event = Event.find(params[:event_id])

    send_data event.body, filename: "event-#{event.id}.json", type: "application/json"
  end
end
