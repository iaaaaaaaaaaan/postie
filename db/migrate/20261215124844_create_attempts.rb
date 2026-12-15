class CreateAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :attempts do |t|
      t.references :delivery, null: false, foreign_key: { on_delete: :cascade }
      t.datetime :sent_at, null: false
      t.integer :duration, null: false
      t.text :request_body, null: false
      t.integer :response_code
      t.text :response_body
      t.text :error

      t.timestamps
    end
  end
end
