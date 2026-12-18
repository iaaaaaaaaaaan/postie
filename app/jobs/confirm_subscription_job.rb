class ConfirmSubscriptionJob < ApplicationJob
  queue_as :default

  retry_on(UrlCheck::Unconfirmed, wait: :polynomially_longer, attempts: 5) { |job, error| job.url_check&.give_up_confirming(error) }

  def perform(id)
    url_check&.confirm
  end

  # A source keeps only its last checks, and confirms each once.
  def url_check
    UrlCheck.where.not(confirm_url: nil).find_by(id: arguments.first)
  end
end
