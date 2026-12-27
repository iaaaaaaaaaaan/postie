class Destinations::SigningSecretsController < ApplicationController
  def update
    destination = Destination.staying.find(params[:destination_id])
    raise ActiveRecord::RecordNotFound unless destination.signed?

    destination.replace_signing_secret

    redirect_to edit_destination_path(destination), status: :see_other, notice: "Replaced the signing secret of #{destination.name}.", about: helpers.dom_id(destination, :change)
  end
end
