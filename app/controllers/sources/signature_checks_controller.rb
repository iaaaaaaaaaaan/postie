class Sources::SignatureChecksController < ApplicationController
  def update
    source = Source.find(params[:source_id])
    source.update!(params.expect(source: [ :signature_check ]))

    redirect_to source, status: :see_other, notice: source.checker ? "postie checks signatures now." : "postie does not check signatures now.", about: helpers.dom_id(source, :change)
  end
end
