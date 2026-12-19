# One turn of the line of a subscription.
class SubscriptionLineJob < LineJob
  private
    def line_of(id) = Subscription.find(id)
end
