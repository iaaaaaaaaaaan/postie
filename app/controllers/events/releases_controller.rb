class Events::ReleasesController < ApplicationController
  def create
    event = Event.find(params[:event_id])
    sent = event.held_back? ? event.send_anyway : event.send_late

    if sent.positive?
      # The scene of a first run speaks of one message, so a notice of several is not about its event.
      about = helpers.dom_id(event, (:deliveries if sent > 1))
      redirect_back_or_to event, status: :see_other, notice: "Sent event #{event.id} to #{helpers.pluralize sent, "connection"}.", about:
    elsif event.held_back? || event.source.connections.none?
      redirect_back_or_to event, status: :see_other, alert: "#{event.source.name} has no connection that can send it."
    else
      redirect_back_or_to event, status: :see_other, alert: "postie sent this event already."
    end
  end
end
