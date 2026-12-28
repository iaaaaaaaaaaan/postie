class Events::BodiesController < ApplicationController
  def show
    events = Current.project.events.without_body("octet_length(raw_body) AS raw_size")
    event = events.find(params[:event_id])

    if event.raw_size
      send_in_pieces event, :raw_body, filename: "event-#{event.id}.txt", type: "text/plain"
    else
      send_in_pieces event, :body, filename: "event-#{event.id}.json", type: "application/json"
    end
  end
end
