# Each delivery keeps which fields of the event its message found, and postie finds a lost one there. Nothing from before says
# that, so an open alarm goes, and a field is known again once 30 more events had it.
class FindLostFieldsInDeliveries < ActiveRecord::Migration[8.1]
  def up
    drop_table :shapes
    drop_table :lost_fields

    add_column :deliveries, :fields_found, :jsonb

    create_table :lost_fields do |t|
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :path, null: false
      t.string :topics, null: false, array: true, default: []
      t.datetime :since, null: false
      t.datetime :closed_at

      t.timestamps
      t.index %i[ connection_id path ], unique: true
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
