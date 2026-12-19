class CreateShapes < ActiveRecord::Migration[8.1]
  def change
    create_table :shapes do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :topic, null: false
      t.jsonb :fields, null: false, default: {}
      t.bigint :last_event_id, null: false, default: 0

      t.timestamps
      t.index %i[ source_id topic ], unique: true
    end
  end
end
