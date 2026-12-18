class CreateWatches < ActiveRecord::Migration[8.1]
  def change
    create_table :watches do |t|
      t.references :source, index: { unique: true }, null: false, foreign_key: { on_delete: :cascade }
      t.text :url, null: false
      t.integer :every, null: false, default: 15
      t.string :items_path
      t.string :id_path
      t.string :sign_in, null: false, default: "none"
      t.text :credentials
      t.string :etag
      t.string :last_modified
      t.datetime :looked_at
      t.datetime :next_look_at, null: false, index: true
      t.integer :failures, null: false, default: 0

      t.timestamps
    end
  end
end
