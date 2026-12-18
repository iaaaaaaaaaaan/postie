class CreateRefusedRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :refused_requests do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.integer :status, null: false
      t.string :reason, null: false
      t.boolean :passes, null: false
      t.string :request_method, null: false
      t.text :query_string, null: false
      t.jsonb :headers, null: false
      t.bigint :size, null: false
      # Binary, because a refused body can hold bytes that are not text.
      t.binary :body

      t.timestamps
    end
  end
end
