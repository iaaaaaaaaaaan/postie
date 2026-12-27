class Sources::SignatureChecksController < ApplicationController
  def update
    source = Source.staying.find(params[:source_id])
    source.change_check(params.expect(source: [ :signature_check ])[:signature_check])

    redirect_to source, status: :see_other, notice: source.checker ? "postie checks signatures now." : "postie does not check signatures now.", about: helpers.dom_id(source, :signature_check)
  end
end
