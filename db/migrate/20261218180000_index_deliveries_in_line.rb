class IndexDeliveriesInLine < ActiveRecord::Migration[8.1]
  def change
    add_index :deliveries, %i[ connection_id id ], where: "status = 'pending'", name: "index_deliveries_in_line"
    add_index :deliveries, %i[ connection_id delivered_at ]
  end
end
