# In SQL, because Rails would copy the table of projects to add the foreign key, and drop the old one.
class AddAlertDestinationToProjects < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      ALTER TABLE projects ADD COLUMN alert_destination_id integer REFERENCES destinations (id) ON DELETE SET NULL
    SQL
  end

  def down
    execute "ALTER TABLE projects DROP COLUMN alert_destination_id"
  end
end
