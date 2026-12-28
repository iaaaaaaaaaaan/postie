class Sources::SignatureChecksController < ApplicationController
  def update
    source = Current.project.sources.staying.find(params[:source_id])
    source.change_check(params.expect(source: [ :signature_check ])[:signature_check])

    if source.checker
      redirect_to source, status: :see_other, notice: "postie checks signatures now.",
        about: helpers.dom_id(source, :signature_check)
    else
      redirect_to source, status: :see_other, notice: "postie does not check signatures now."
    end
  end
end
