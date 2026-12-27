class RecheckRefusedRequestsJob < ApplicationJob
  queue_as :default

  # Two bodies of 25 MiB at once in the workers can take more memory than the server has.
  limits_concurrency to: 1, key: "all", group: "LargeDeliveryJob"
  discard_on ActiveRecord::RecordNotFound
  after_perform { ApplicationRecord.drop_buffers }

  def perform(source_id)
    Source.find(source_id).recheck_large_refused_requests
  end
end
