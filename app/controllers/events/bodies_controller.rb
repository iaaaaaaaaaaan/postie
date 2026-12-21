class Events::BodiesController < ApplicationController
  def show
    event = Event.find(params[:event_id])

    if event.raw_body
      send_data event.raw_body, filename: "event-#{event.id}.txt", type: "text/plain"
    else
      send_data event.body, filename: "event-#{event.id}.json", type: "application/json"
    end

    ApplicationRecord.drop_buffers if (event.raw_body || event.body).bytesize > Transform::LARGE_EVENT
  end
end
