class DeliveryJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  # The job that delivers an event whose body has so many bytes.
  def self.for(bytes)
    bytes > Transform::LARGE_EVENT ? LargeDeliveryJob : DeliveryJob
  end

  def perform(id)
    Delivery.waiting.due.eager_load(connection: :destination).find_by(id:)&.deliver_or_line_up
  end
end
