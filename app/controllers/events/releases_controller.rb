class Events::ReleasesController < ApplicationController
  def create
    event = Event.find(params[:event_id])
    sent = event.send_anyway

    if sent.positive?
      redirect_to event, status: :see_other, notice: "Sent event #{event.id} to #{helpers.pluralize sent, "connection"}."
    elsif event.held_back?
      redirect_to event, status: :see_other, alert: "#{event.source.name} has no connection that can send it."
    else
      redirect_to event, status: :see_other, alert: "postie sent this event already."
    end
  end
end
