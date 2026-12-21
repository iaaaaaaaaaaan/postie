# A source takes events by webhook only. One that got mail keeps its events, and takes any webhook at the URL of its token.
# postie answered 200 to each mail that it refused.
class TurnMailSourcesIntoWebhookSources < ActiveRecord::Migration[8.1]
  def change
    up_only { execute "UPDATE sources SET kind = 'generic' WHERE kind = 'mail'" }
    change_column_null :refused_requests, :status, false, 200
  end
end
