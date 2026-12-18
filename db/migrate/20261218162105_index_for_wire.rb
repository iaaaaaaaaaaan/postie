# Concurrently, because a lock on these tables would hold up the webhooks that arrive during a deploy.
class IndexForWire < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :events, :created_at, algorithm: :concurrently
    add_index :events, %i[ source_id id ], algorithm: :concurrently
    remove_index :events, :source_id, algorithm: :concurrently

    add_index :deliveries, :created_at, algorithm: :concurrently
    add_index :deliveries, %i[ connection_id status created_at ], include: :event_id, algorithm: :concurrently
    remove_index :deliveries, :connection_id, algorithm: :concurrently
    add_index :deliveries, :event_id, where: "status IN ('pending', 'failed')", name: "index_deliveries_on_event_id_unless_settled", algorithm: :concurrently
  end
end
