# Concurrently, because a lock on these tables would hold up the webhooks that arrive during a deploy.
class IndexForWire < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    index :events, :created_at
    index :events, %i[ source_id id ]
    index :deliveries, :created_at
    index :deliveries, %i[ connection_id status created_at ], include: :event_id
    index :deliveries, :event_id, where: "status = 'pending' OR status = 'failed'", name: "index_deliveries_on_event_id_unless_settled"

    unindex :events, "index_events_on_source_id"
    unindex :deliveries, "index_deliveries_on_connection_id"
  end

  def down
    index :events, :source_id
    index :deliveries, :connection_id

    unindex :events, "index_events_on_created_at"
    unindex :events, "index_events_on_source_id_and_id"
    unindex :deliveries, "index_deliveries_on_created_at"
    unindex :deliveries, "index_deliveries_on_connection_id_and_status_and_created_at"
    unindex :deliveries, "index_deliveries_on_event_id_unless_settled"
  end

  private
    # A deploy that stops here leaves some indexes behind, and the last one broken. So the next one builds each anew.
    def index(table, columns, name: index_name(table, column: columns), **options)
      unindex table, name
      add_index table, columns, name:, algorithm: :concurrently, **options
    end

    def unindex(table, name)
      remove_index table, name:, if_exists: true, algorithm: :concurrently
    end
end
