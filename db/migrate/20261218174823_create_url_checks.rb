class CreateUrlChecks < ActiveRecord::Migration[8.1]
  def change
    create_table :url_checks do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.string :request_method, null: false
      t.integer :status, null: false
      t.boolean :passed, null: false
      t.string :note, null: false
      t.text :confirm_url

      t.timestamps
    end
  end
end
