# In parts, because a lock on events while an index builds or a foreign key checks each row would hold up the webhooks
# that arrive during a deploy. A deploy that stops here leaves some parts behind, so the next one builds what is missing.
class AddPastedByToEvents < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    add_reference :events, :pasted_by, index: false, if_not_exists: true
    remove_index :events, :pasted_by_id, if_exists: true, algorithm: :concurrently
    add_index :events, :pasted_by_id, where: "pasted_by_id IS NOT NULL", algorithm: :concurrently
    add_foreign_key :events, :users, column: :pasted_by_id, on_delete: :nullify, validate: false, if_not_exists: true
    validate_foreign_key :events, column: :pasted_by_id
  end

  def down
    remove_reference :events, :pasted_by, foreign_key: { to_table: :users }
  end
end
