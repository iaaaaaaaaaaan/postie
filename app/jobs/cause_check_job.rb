class CauseCheckJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound

  def perform(id)
    Cause::Check.find(id).run
  end
end
