class Sources::AdmissionsController < ApplicationController
  def create
    source = Source.staying.find(params[:source_id])
    count = source.let_in_refused_requests

    if count.zero?
      source.recheck_refused_requests
      redirect_to source, status: :see_other, alert: "None of the refused requests pass now."
    else
      redirect_to source, status: :see_other, notice: "Let #{helpers.pluralize count, "request"} in, oldest first.", about: nil
    end
  end
end
