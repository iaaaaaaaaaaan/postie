class Sources::SamplesController < ApplicationController
  def create
    source = Source.find(params[:source_id])
    kind = source.sender || Source::Kind.find(params[:kind])
    raise ActionController::BadRequest unless kind

    case source.receive(source.sample(kind, forged: params[:forged].present?))
    in Event => event
      event.answered
      redirect_back_or_to source, status: :see_other, notice: "Sent a sample. It is event #{event.id}.", about: helpers.dom_id(event)
    in Source::Intake::Refusal(status:)
      redirect_back_or_to source, status: :see_other, notice: "Sent one with a wrong signature. postie answered #{status} and kept no event.", about: nil
    end
  end
end
