class CreateDrafts < ActiveRecord::Migration[8.1]
  def change
    create_table :drafts do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :connection, foreign_key: { on_delete: :cascade }
      t.references :source, foreign_key: { on_delete: :nullify }
      t.references :destination, foreign_key: { on_delete: :nullify }
      t.references :event, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.json :transform
      t.json :kept, null: false, default: {}
      t.string :began_from
      t.timestamps

      t.index %i[ user_id connection_id ], unique: true
      t.index :user_id, unique: true, where: "connection_id IS NULL", name: "index_drafts_on_user_id_of_new_connection"
    end
  end
end
