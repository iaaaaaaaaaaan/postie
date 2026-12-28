# Tells people what is new, see Cause::Alerts and LostField, and sends each alert, see Alert. A job too many does no
# harm.
class AlertJob < ApplicationJob
  queue_as :default

  # So a channel or a mail server that does not answer takes one thread from the messages, for which config/queue.yml
  # has one more.
  limits_concurrency to: 1, key: "all"
  discard_on ActiveRecord::RecordNotFound

  def perform
    Cause.alert
    LostField.alert
    Alert.deliver_all
  end
end
