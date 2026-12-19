# Tells an agent that a person refused its subscription. What the agent does not hear now, its next request at /mcp says.
class SubscriptionRefusedJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound
  retry_on(Destination::Agent::Unheard, wait: :polynomially_longer, attempts: 4) { }

  def perform(id)
    Subscription.find(id).then { it.destination.say_refused(it) }
  end
end
