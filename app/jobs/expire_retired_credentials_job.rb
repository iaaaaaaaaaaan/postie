class ExpireRetiredCredentialsJob < ApplicationJob
  queue_as :default

  def perform
    RetiredCredential.expire
  end
end
