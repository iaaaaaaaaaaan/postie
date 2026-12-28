class Events::ReleasesController < ApplicationController
  def create
    event = Current.project.events.find(params[:event_id])
    sent = event.release

    if sent.positive?
      # The scene of a first run speaks of one message, so a notice of several is not about its event.
      about = helpers.dom_id(event, (:deliveries if sent > 1))
      notice = "Sent event #{event.id} to #{helpers.pluralize sent, "connection"}."
      redirect_back_or_to event, status: :see_other, notice:, about:
    elsif event.deliveries.staying.exists?
      redirect_back_or_to event, status: :see_other, alert: "postie sent this event already."
    else
      alert = "#{event.source.name} has no connection that can send it."
      redirect_back_or_to event, status: :see_other, alert:
    end
  end
end
