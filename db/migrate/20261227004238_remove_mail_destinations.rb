# postie sends to Slack, Discord and HTTP endpoints. A mail address goes with its connections and their deliveries. Of a
# connection that once went to one and goes elsewhere now, the messages that were written for a mail go, and the tries that went
# by mail, since postie no longer knows what a mail server means by its answer.
class RemoveMailDestinations < ActiveRecord::Migration[8.1]
  def up
    execute "DELETE FROM destinations WHERE type = 'Destination::Mail'"
    execute "DELETE FROM connection_versions WHERE kind = 'mail'"
    execute "DELETE FROM attempts WHERE request_line LIKE 'To: %'"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
