class Causes::DismissalsController < ApplicationController
  def create
    cause = Current.project.causes.find(params[:cause_id])
    count = cause.dismiss(by: Current.user, failed_until: Time.zone.iso8601(params.expect(:failed_until)))

    deliveries = helpers.pluralize(helpers.number_with_delimiter(count), "delivery")
    counts = count == 1 ? "counts" : "count"

    redirect_back_or_to wire_path, status: :see_other,
      notice: "#{deliveries} of #{cause.place.name} no longer #{counts} as failed.", about: helpers.dom_class(Cause)
  rescue ArgumentError
    head :bad_request
  end
end
