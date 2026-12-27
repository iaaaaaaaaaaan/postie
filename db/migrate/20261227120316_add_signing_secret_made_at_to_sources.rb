class AddSigningSecretMadeAtToSources < ActiveRecord::Migration[8.1]
  # remove_column copies the table and drops the old one, and all events go with that.
  def up
    add_column :sources, :signing_secret_made_at, :datetime
    execute "UPDATE sources SET signing_secret_made_at = updated_at WHERE signing_secret_made"
    execute "ALTER TABLE sources DROP COLUMN signing_secret_made"
  end

  def down
    add_column :sources, :signing_secret_made, :boolean, default: false, null: false
    execute "UPDATE sources SET signing_secret_made = TRUE WHERE signing_secret_made_at IS NOT NULL"
    execute "ALTER TABLE sources DROP COLUMN signing_secret_made_at"
  end
end
