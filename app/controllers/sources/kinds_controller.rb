# Another service for a source that waits for its first webhook.
class Sources::KindsController < ApplicationController
  def update
    source = Source.find(params[:source_id])

    if source.change_sender(params.expect(source: [ :kind ])[:kind])
      redirect_back_or_to root_path, status: :see_other, notice: ("postie checks no signatures now, because that check was for another service." if source.saved_change_to_signature_check?), about: helpers.dom_id(source, :change)
    else
      redirect_back_or_to root_path, status: :see_other, alert: "#{source.name} has an event already, so postie changed nothing. You can still edit it under Sources."
    end
  end
end
