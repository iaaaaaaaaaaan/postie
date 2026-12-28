# Where the alerts of a project go: to a channel, or without one by mail.
class AlertChannelsController < ApplicationController
  def update
    if params[:destination_id].present?
      send_alerts_to Current.project.destinations.staying.chats.find(params[:destination_id])
    else
      Current.project.update!(alert_destination: nil)
      redirect_to destinations_path, status: :see_other, notice: "Alerts go by mail now.", about: "alerts"
    end
  end

  private
    # The person waits while the channel gets its first message.
    def send_alerts_to(channel)
      let_other_requests_run
      complaint = Deadline.within(TestDelivery::TIME_LIMIT) { Current.project.send_alerts_to(channel) }

      if complaint
        redirect_to destinations_path, status: :see_other,
          alert: "#{channel.name} did not take a first message, so nothing changed. #{complaint}"
      else
        redirect_to destinations_path, status: :see_other, notice: "postie sent a first message to #{channel.name}."
      end
    end
end
