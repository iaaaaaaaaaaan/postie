# One turn of the line of a destination, or a few that follow each other quickly.
class LineJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  # Without a turn, it takes the one that it finds.
  def perform(destination_id, *turn)
    Destination.find(destination_id).take_turns(*turn)
  end
end
