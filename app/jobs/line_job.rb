# One turn of the line of a destination, or a few that follow each other quickly.
class LineJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(destination_id)
    Destination.find(destination_id).take_turns
  end
end
