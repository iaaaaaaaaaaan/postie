class Deliveries::DismissalsController < ApplicationController
  def create
    delivery = Current.project.deliveries.find(params[:delivery_id])
    dismissed = Delivery.where(id: delivery).dismiss(by: Current.user).positive?

    redirect_to delivery.event, status: :see_other, alert: ("Nothing changed, because this delivery no longer counts as failed." unless dismissed)
  end
end
