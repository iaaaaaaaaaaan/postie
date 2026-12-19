class Sources::TokensController < ApplicationController
  include KeepsOldCredentials

  def update
    source = Source.find(params[:source_id])
    source.replace_token(keep:)

    redirect_to source, status: :see_other, notice: "Replaced the #{source.token_name} of #{source.name}. #{old_one_works}"
  end
end
