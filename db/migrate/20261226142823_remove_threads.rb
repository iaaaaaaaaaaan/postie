# A message goes out by itself, whatever came before it. What stays of the conversations is the issues that postie knows in
# a tracker, which belong to their destination.
class RemoveThreads < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE connections SET transform = transform - 'thread'"
    execute "UPDATE connection_versions SET transform = transform - 'thread'"
    execute "DELETE FROM lost_fields WHERE read_as = '{thread}'"
    execute "UPDATE lost_fields SET read_as = array_remove(read_as, 'thread')"
    execute "DELETE FROM conversations WHERE destination_id IS NULL"

    remove_check_constraint :conversations, name: "conversations_have_one_owner"
    remove_reference :conversations, :connection
    change_column_null :conversations, :destination_id, false
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
