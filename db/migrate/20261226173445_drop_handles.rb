# Whoever writes a message for Slack or Discord types the ID of the person that it mentions. A value that was a mention stays
# as text, and the change log forgets the names that a person had elsewhere.
class DropHandles < ActiveRecord::Migration[8.1]
  def up
    %w[ connections connection_versions ].each do |table|
      execute <<~SQL
        UPDATE #{table} SET transform = regexp_replace(transform::text, '(, )?\\{"fn": "person"\\}', '', 'g')::jsonb WHERE transform::text LIKE '%{"fn": "person"}%'
      SQL
    end
    Change.where(subject_type: "User").find_each { it.delete if it.aspects.any? && it.aspects.all? { it.name.start_with?("handle.") } }

    drop_table :handles
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
