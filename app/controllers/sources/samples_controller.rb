class Sources::SamplesController < ApplicationController
  def create
    source = Source.find(params[:source_id])
    kind = source.sender || Source::Kind.find(params[:kind])
    raise ActionController::BadRequest unless kind&.sample?

    forged = params[:forged].present?

    case source.receive(source.sample(kind, forged:))
    in Event => event
      event.answered
      redirect_back_or_to source, status: :see_other, notice: "Sent a sample. It is event #{event.id}.", about: helpers.dom_id(event)
    in Source::Intake::Refusal(status:) if forged
      redirect_back_or_to source, status: :see_other, notice: "Sent one with a wrong signature. postie answered #{status} and kept no event.", about: nil
    in Source::Intake::Refusal(status:) => refusal
      redirect_back_or_to source, status: :see_other, alert: "postie answered #{status} to the sample. #{refusal.words}"
    end
  end
end
