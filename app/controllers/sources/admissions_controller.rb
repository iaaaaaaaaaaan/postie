class Sources::AdmissionsController < ApplicationController
  def create
    source = Current.project.sources.staying.find(params[:source_id])
    count = source.let_in_refused_requests

    if count.zero?
      source.recheck_refused_requests
      redirect_to source, status: :see_other, alert: "None of the refused requests pass now."
    else
      redirect_to source, status: :see_other, notice: "Let #{helpers.pluralize count, "request"} in, oldest first."
    end
  end
end
