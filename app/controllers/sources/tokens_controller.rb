class Sources::TokensController < ApplicationController
  include KeepsOldCredentials

  def update
    source = Source.staying.find(params[:source_id])
    source.replace_token(keep:)

    redirect_to source, status: :see_other, notice: "Replaced the URL of #{source.name}. #{old_one_works}", about: helpers.dom_id(source, :change)
  end
end
