class Destinations::SigningSecretsController < ApplicationController
  def update
    destination = Destination::Http.find(params[:destination_id])
    destination.replace_signing_secret

    redirect_to edit_destination_path(destination), status: :see_other, notice: "Replaced the signing secret of #{destination.name}."
  end
end
