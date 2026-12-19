class CreateSubscriptions < ActiveRecord::Migration[8.1]
  def change
    create_table :subscriptions do |t|
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.string :uid, null: false, index: { unique: true }
      t.text :url, null: false
      t.text :secret, null: false
      t.text :previous_secret
      t.datetime :secret_replaced_at
      t.string :decision, null: false, default: "waiting"
      t.references :decided_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :decided_at
      t.integer :per_hour, null: false, default: 60
      t.datetime :full_until
      t.datetime :ends_at

      t.timestamps
    end
  end
end
