# In SQL, as the one before.
class AddDestinationToAlerts < ActiveRecord::Migration[8.1]
  def up
    execute "ALTER TABLE alerts ADD COLUMN destination_id integer REFERENCES destinations (id) ON DELETE CASCADE"
    add_index :alerts, :destination_id
    add_column :alerts, :good, :boolean, null: false, default: false
  end

  def down
    remove_index :alerts, :destination_id
    execute "ALTER TABLE alerts DROP COLUMN destination_id"
    execute "ALTER TABLE alerts DROP COLUMN good"
  end
end
