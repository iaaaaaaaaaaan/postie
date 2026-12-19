class Deliveries::DismissalsController < ApplicationController
  def create
    delivery = Delivery.find(params[:delivery_id])
    dismissed = Delivery.where(id: delivery).dismiss(by: Current.user).positive?

    redirect_to delivery.event, status: :see_other, alert: ("Nothing changed, because this delivery is not failed any more." unless dismissed)
  end
end
