# Another service for a source that waits for its first webhook.
class Sources::KindsController < ApplicationController
  def update
    source = Source.find(params[:source_id])

    if source.change_sender(params.expect(source: [ :kind ])[:kind])
      redirect_back_or_to root_path, status: :see_other, notice: notice_for(source)
    else
      redirect_back_or_to root_path, status: :see_other, alert: "#{source.name} has an event already, so postie changed nothing. You can still edit it under Sources."
    end
  end

  private
    def notice_for(source)
      waits = source.sender ? "postie waits for #{source.sender.title} now." : "postie waits for any service now."

      [ waits, ("It checks no signatures, because that check was for another service." if source.saved_change_to_signature_check?) ].compact.join(" ")
    end
end
