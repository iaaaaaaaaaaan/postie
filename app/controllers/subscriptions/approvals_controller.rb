class Subscriptions::ApprovalsController < ApplicationController
  def create
    subscription = Subscription.find(params[:subscription_id])
    held = subscription.approve(Current.user)

    redirect_to edit_destination_path(subscription.destination), status: :see_other,
      **(held ? { notice: "Approved #{subscription.connection.name}.#{" #{helpers.pluralize(held, "event")} #{held == 1 ? "goes" : "go"} out now, oldest first." if held.positive?}" } : { alert: "This subscription does not wait for an approval any more." })
  end
end
