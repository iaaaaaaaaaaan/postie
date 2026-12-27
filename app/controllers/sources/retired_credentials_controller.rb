class Sources::RetiredCredentialsController < ApplicationController
  def destroy
    source = Source.staying.find(params[:source_id])
    old_one = source.retired_credentials.find(params[:id]).destroy!

    redirect_to source, status: :see_other, notice: "The old #{old_one.thing} stopped working.", about: helpers.dom_id(source, :change)
  end
end
