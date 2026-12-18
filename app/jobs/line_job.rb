# One turn of the line of a destination.
class LineJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(destination_id)
    destination = Destination.find(destination_id)
    left = (destination.next_turn_at || return) - Time.current
    sleep left if left.between?(0, Destination::SOON)
    destination.take_turn
  end
end
