class Sources::SamplesController < ApplicationController
  def create
    source = Current.project.sources.staying.find(params[:source_id])
    kind = source.sender || Source::Kind.find(params[:kind])
    raise ActionController::BadRequest unless kind

    event = source.receive(source.sample(kind))
    notice = "Sent a sample. It is event #{event.id}."
    redirect_back_or_to source, status: :see_other, notice:, about: helpers.dom_id(event)
  end
end
