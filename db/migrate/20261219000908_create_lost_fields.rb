class CreateLostFields < ActiveRecord::Migration[8.1]
  def change
    create_table :lost_fields do |t|
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :path, null: false
      t.string :moved_to
      t.string :read_as, null: false
      t.string :topics, null: false, array: true, default: []
      t.datetime :since, null: false
      t.bigint :first_event_id, null: false
      t.bigint :last_event_id, null: false
      t.bigint :event_ids, null: false, array: true, default: []
      t.datetime :settled_at
      t.datetime :closed_at

      t.timestamps
      t.index %i[ connection_id path ], unique: true
    end
  end
end
