class WatchJob < ApplicationJob
  queue_as :default

  # A stranger can take its time to answer. Two at once leave a thread for the deliveries.
  limits_concurrency to: 2, key: "all"

  # Another job may have looked since this one was made.
  def perform(id)
    Watch.due.look_at(id)
  end
end
