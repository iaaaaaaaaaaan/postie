class DeliveryJob < ApplicationJob
  queue_as :default

  def perform(id)
    Delivery.transaction do
      Delivery.due.lock("FOR UPDATE SKIP LOCKED").find_by(id:)&.deliver
    end
  end
end
