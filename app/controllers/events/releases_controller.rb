class Events::ReleasesController < ApplicationController
  def create
    event = Event.find(params[:event_id])
    sent = event.repeat? ? event.send_anyway : event.send_late

    if sent.positive?
      redirect_back_or_to event, status: :see_other, notice: "Sent event #{event.id} to #{helpers.pluralize sent, "connection"}.", about: (helpers.dom_id(event) if sent == 1)
    elsif event.held_back? || event.source.connections.none?
      redirect_back_or_to event, status: :see_other, alert: "#{event.source.name} has no connection that can send it."
    else
      redirect_back_or_to event, status: :see_other, alert: "postie sent this event already."
    end
  end
end
