class DeliveryJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(id)
    Delivery.waiting.due.eager_load(connection: :destination).find_by(id:)&.deliver_or_line_up
  end
end
