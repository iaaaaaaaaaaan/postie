class CreateDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :deliveries do |t|
      t.references :event, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }
      t.string :status, null: false, default: "pending"
      t.text :last_error
      t.datetime :delivered_at

      t.timestamps

      t.index [ :event_id, :connection_id ], unique: true
    end
  end
end
