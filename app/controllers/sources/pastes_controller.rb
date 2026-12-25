class Sources::PastesController < ApplicationController
  include DeletionKnown

  def create
    @source = Source.find(params[:source_id])
    @text = pasted_text

    case @source.paste(@text, by: Current.user)
    in Event => event
      redirect_back_or_to @source, status: :see_other, notice: "postie made event #{event.id} of what you pasted.", about: helpers.dom_id(event)
    in Source::Intake::Refusal => refusal
      @reason = refusal.words
      respond_to do |format|
        format.turbo_stream { render status: :unprocessable_content }
        format.html { redirect_back_or_to @source, status: :see_other, alert: "postie made no event of what you pasted. #{@reason}" }
      end
    end
  end

  private
    # The form sends one text in the body. A URL with a paste in it would be in the log of every server on its way.
    def pasted_text
      raise ActionController::BadRequest, "A paste goes in the body of the request." if request.query_parameters.key?("paste")

      params.expect(paste: [ :text ])[:text]
    end

    # A page can still wait for a source that is deleted elsewhere.
    def place_in_log = "source:#{params[:source_id]}"
end
