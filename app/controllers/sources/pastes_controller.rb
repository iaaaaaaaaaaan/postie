class Sources::PastesController < ApplicationController
  include DeletionKnown

  def create
    @source = Source.find(params[:source_id])
    @text = params.dig(:paste, :text).to_s

    case @source.paste(@text, by: Current.user)
    in Event => event
      redirect_back_or_to @source, status: :see_other, notice: "postie made event #{event.id} of what you pasted."
    in Source::Intake::Refusal(reason:)
      @reason = reason
      respond_to do |format|
        format.turbo_stream { render status: :unprocessable_content }
        format.html { redirect_back_or_to @source, status: :see_other, alert: "postie made no event of what you pasted. #{reason}" }
      end
    end
  end

  private
    # A page can still wait for a source that is deleted elsewhere.
    def place_in_log = "source:#{params[:source_id]}"
end
