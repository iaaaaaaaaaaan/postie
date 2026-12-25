class Sources::UrlChecksController < ApplicationController
  def create
    source = Source.find(params[:source_id])
    raise ActionController::BadRequest unless source.sender&.handshake&.sample?

    answer = source.check_url
    redirect_to source, status: :see_other, notice: "Sent #{source.sender.title}'s check. postie answered #{answer.status}.", about: helpers.dom_id(source, :url_check)
  end
end
