class CreateConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :connections do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.references :destination, null: false, foreign_key: { on_delete: :cascade }
      t.text :template, null: false

      t.timestamps
    end
  end
end
