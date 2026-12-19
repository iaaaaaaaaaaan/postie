# An issue belongs to the destination, so every connection of a source and every test finds the same one.
class AddDestinationToConversations < ActiveRecord::Migration[8.1]
  def change
    change_column_null :conversations, :connection_id, true
    reversible { |direction| direction.down { execute "DELETE FROM conversations WHERE connection_id IS NULL" } }
    add_reference :conversations, :destination, foreign_key: { on_delete: :cascade }
    add_check_constraint :conversations, "num_nonnulls(connection_id, destination_id) = 1", name: "conversations_have_one_owner"
  end
end
