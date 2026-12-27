class DeletionJob < ApplicationJob
  queue_as :default

  # One at a time, so that a long one leaves the other threads to messages. Change.finish_deletions asks again in a
  # minute.
  limits_concurrency to: 1, key: "all", on_conflict: :discard

  def perform(change_id)
    Change.find_by(id: change_id)&.finish_deletion
  end
end
