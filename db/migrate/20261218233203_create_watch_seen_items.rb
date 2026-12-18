class CreateWatchSeenItems < ActiveRecord::Migration[8.1]
  def change
    create_table :watch_seen_items do |t|
      t.references :watch, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :key, null: false

      t.index [ :watch_id, :key ], unique: true
    end
  end
end
