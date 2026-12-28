class CreateAlerts < ActiveRecord::Migration[8.1]
  def change
    create_table :alerts do |t|
      t.references :membership, foreign_key: { on_delete: :cascade }
      t.string :about, null: false
      t.string :title, null: false
      t.json :sentences, null: false
      t.string :link_text
      t.string :url
      t.integer :tries, null: false, default: 0
      t.datetime :claimed_until

      t.timestamps
    end
  end
end
