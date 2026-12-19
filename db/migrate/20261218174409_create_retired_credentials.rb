class CreateRetiredCredentials < ActiveRecord::Migration[8.1]
  def change
    create_table :retired_credentials do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.string :token, index: { unique: true }
      t.text :signing_secret
      t.datetime :works_until, null: false
      t.check_constraint "num_nonnulls(token, signing_secret) = 1", name: "retired_credentials_is_one"

      t.timestamps
    end
  end
end
