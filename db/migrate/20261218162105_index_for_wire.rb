class IndexForWire < ActiveRecord::Migration[8.1]
  def change
    add_index :events, :created_at
    add_index :events, %i[ source_id id ]
    remove_index :events, :source_id

    add_index :deliveries, :created_at
    add_index :deliveries, %i[ connection_id status created_at ], include: :event_id
    remove_index :deliveries, :connection_id
    add_index :deliveries, :event_id, where: "status IN ('pending', 'failed')", name: "index_deliveries_on_event_id_unless_settled"
  end
end
