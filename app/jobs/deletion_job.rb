class DeletionJob < ApplicationJob
  queue_as :default

  def perform(change_id)
    Change.find_by(id: change_id)&.finish_deletion
  end
end
