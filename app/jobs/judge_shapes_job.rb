# One at a time, so that a judge with much to look at leaves the other threads of the worker to the deliveries. The next
# one finds what came in the meantime.
class JudgeShapesJob < ApplicationJob
  queue_with_priority 10 # after every delivery

  limits_concurrency key: "shapes", duration: 15.minutes, on_conflict: :discard

  def perform
    Shape.judge
  end
end
