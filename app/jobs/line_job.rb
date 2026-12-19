# One turn of the line of a destination.
class LineJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(id)
    line = line_of(id)
    left = (line.next_turn_at || return) - Time.current
    sleep left if left.between?(0, Destination::SOON)
    line.take_turn
  end

  private
    def line_of(id) = Destination.find(id)
end
