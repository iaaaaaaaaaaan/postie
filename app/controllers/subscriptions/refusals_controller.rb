class Subscriptions::RefusalsController < ApplicationController
  def create
    subscription = Subscription.find(params[:subscription_id])
    refused = subscription.refuse(Current.user)

    redirect_to edit_destination_path(subscription.destination), status: :see_other,
      **(refused ? { notice: "Refused #{subscription.connection.name}. Nothing more goes to it." } : { alert: "This subscription has ended already." })
  end
end
