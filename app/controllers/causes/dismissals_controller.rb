class Causes::DismissalsController < ApplicationController
  def create
    cause = Cause.find(params[:cause_id])
    count = cause.dismiss(by: Current.user, failed_until: Time.zone.iso8601(params.expect(:failed_until)))

    redirect_back_or_to root_path, status: :see_other, notice: "#{helpers.pluralize helpers.number_with_delimiter(count), "delivery"} of #{cause.target.name} no longer #{count == 1 ? "counts" : "count"} as failed.", about: helpers.dom_class(Cause)
  rescue ArgumentError
    head :bad_request
  end
end
