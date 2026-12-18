class CreateConversations < ActiveRecord::Migration[8.1]
  def change
    create_table :conversations do |t|
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }
      t.string :key, null: false, index: { unique: true }
      t.jsonb :root

      t.timestamps
    end
  end
end
