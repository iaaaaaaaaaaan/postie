class SubscriptionsController < ApplicationController
  def update
    subscription = Subscription.find(params[:id])
    changed = subscription.change_cap(params.expect(subscription: [ :per_hour ])[:per_hour])

    redirect_to edit_destination_path(subscription.destination), status: :see_other,
      **(changed ? { notice: "#{subscription.destination.name} takes #{subscription.per_hour} events an hour from #{subscription.source.name} now." } : { alert: subscription.errors.full_messages.to_sentence })
  end
end
