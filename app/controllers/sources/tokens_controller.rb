class Sources::TokensController < ApplicationController
  def update
    source = Source.find(params[:source_id])
    source.regenerate_token

    redirect_to source, status: :see_other, notice: "Replaced the URL of #{source.name}."
  end
end
