class MakeChangesPlain < ActiveRecord::Migration[8.1]
  # The lines from before still say who did what, and when, but not what it was before. So they have no Undo.
  def up
    add_column :changes, :details, :json, null: false, default: {}

    execute <<~SQL
      UPDATE changes SET action = 'updated', details = json_object('deletes_at', json_array(NULL, created_at))
      WHERE action = 'deleted'
    SQL
    execute <<~SQL
      UPDATE changes SET action = 'updated', details = json_object('deletes_at', json_array(created_at, NULL))
      WHERE action = 'kept'
    SQL

    remove_index :changes, :undoes_id
    remove_columns :changes, :aspects, :places, :actor_id, :undoes_id
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
