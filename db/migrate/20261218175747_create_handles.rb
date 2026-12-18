class CreateHandles < ActiveRecord::Migration[8.1]
  def change
    create_table :handles do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :kind, null: false
      t.string :name, null: false

      t.timestamps

      t.index [ :user_id, :kind ], unique: true
      t.index "kind, lower(name)", unique: true, name: "index_handles_on_kind_and_lower_name"
    end
  end
end
