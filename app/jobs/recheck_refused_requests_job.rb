class RecheckRefusedRequestsJob < ApplicationJob
  queue_as :default

  limits_concurrency to: 1, key: "all", group: LargeDeliveryJob.name
  discard_on ActiveRecord::RecordNotFound
  after_perform { ApplicationRecord.drop_buffers }

  def perform(source_id)
    Source.find(source_id).recheck_large_refused_requests
  end
end
