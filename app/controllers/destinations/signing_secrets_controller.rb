class Destinations::SigningSecretsController < ApplicationController
  def update
    destination = Current.project.destinations.staying.find(params[:destination_id])
    raise ActiveRecord::RecordNotFound unless destination.signed?

    destination.replace_signing_secret

    redirect_to edit_destination_path(destination), status: :see_other, notice: "Replaced the signing secret of #{destination.name}."
  end
end
