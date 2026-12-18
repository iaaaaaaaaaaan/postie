class DeliveryJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(id)
    Delivery.waiting.due.find_by(id:)&.deliver_or_line_up
  end
end
