# postie sends to Slack, to Discord, by mail and to HTTP endpoints. A destination of another kind goes with its connections and
# their deliveries. So do the messages that were written for one, and the names that it mentioned people by.
class RemoveDestinations < ActiveRecord::Migration[8.1]
  def up
    execute "DELETE FROM destinations WHERE type NOT IN ('Destination::Slack', 'Destination::Discord', 'Destination::Mail', 'Destination::Http')"
    execute "DELETE FROM connection_versions WHERE kind NOT IN ('slack', 'discord', 'mail', 'http')"
    execute "DELETE FROM handles WHERE kind NOT IN ('github', 'slack', 'discord')"

    drop_table :conversations
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
