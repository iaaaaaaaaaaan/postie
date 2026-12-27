class RenameSentAnywayAtToSentAtInEvents < ActiveRecord::Migration[8.1]
  # rename_column copies the table and drops the old one, and all deliveries go with that.
  def up
    execute "ALTER TABLE events RENAME COLUMN sent_anyway_at TO sent_at"
  end

  def down
    execute "ALTER TABLE events RENAME COLUMN sent_at TO sent_anyway_at"
  end
end
