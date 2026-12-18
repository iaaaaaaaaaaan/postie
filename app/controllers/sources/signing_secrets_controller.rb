class Sources::SigningSecretsController < ApplicationController
  def update
    source = Source.find(params[:source_id])

    if source.paste_signing_secret(params.expect(source: [ :signing_secret ])[:signing_secret])
      redirect_to source, status: :see_other, notice: "Saved the secret."
    else
      redirect_to source, status: :see_other, alert: source.errors.full_messages.first
    end
  end
end
