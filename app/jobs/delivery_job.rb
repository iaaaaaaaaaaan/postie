# Sends the next delivery of a destination, see Destination::Line. A job too many does no harm.
class DeliveryJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(destination_id)
    Destination.find(destination_id).take_turn
  end
end
