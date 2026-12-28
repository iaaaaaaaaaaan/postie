class Sources::PastesController < ApplicationController
  def create
    @source = Current.project.sources.staying.find(params[:source_id])
    @text = params.expect(paste: [ :text ])[:text]
    outcome = @source.paste(@text, by: Current.user)

    if outcome.is_a?(Event)
      notice = "postie made event #{outcome.id} of what you pasted."
      redirect_back_or_to @source, status: :see_other, notice:, about: helpers.dom_id(outcome)
    else
      refuse outcome.reason
    end
  end

  private
    def refuse(reason)
      @reason = reason

      respond_to do |format|
        format.turbo_stream { render status: :unprocessable_content }
        format.html do
          alert = "postie made no event of what you pasted. #{reason}"
          redirect_back_or_to @source, status: :see_other, alert:
        end
      end
    end
end
