class CreateEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :events do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.jsonb :headers, null: false
      t.text :body, null: false

      t.timestamps
    end
  end
end
