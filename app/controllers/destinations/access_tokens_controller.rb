class Destinations::AccessTokensController < ApplicationController
  def update
    destination = Destination::Agent.find(params[:destination_id])
    destination.replace_access_token

    redirect_to edit_destination_path(destination), status: :see_other, flash: { access_token: destination.new_access_token, notice: "Replaced the access token of #{destination.name}." }
  end
end
