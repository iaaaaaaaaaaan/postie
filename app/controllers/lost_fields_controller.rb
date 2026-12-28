# "Got it": a person knows that these fields are gone.
class LostFieldsController < ApplicationController
  def destroy
    Current.project.lost_fields.where(id: params.expect(ids: [])).find_each(&:close)

    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.remove("lost-fields") }
      format.html { redirect_back_or_to wire_path, status: :see_other }
    end
  end
end
