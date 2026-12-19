class CreateWatchLooks < ActiveRecord::Migration[8.1]
  def change
    create_table :watch_looks do |t|
      t.references :watch, null: false, foreign_key: { on_delete: :cascade }
      t.integer :status
      t.boolean :passed, null: false
      t.string :note, null: false

      t.timestamps
    end
  end
end
