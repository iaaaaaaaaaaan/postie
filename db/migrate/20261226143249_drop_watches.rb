class DropWatches < ActiveRecord::Migration[8.1]
  def up
    execute "DELETE FROM sources WHERE id IN (SELECT source_id FROM watches)" # and with them their events and connections
    drop_table :watch_seen_items
    drop_table :watch_looks
    drop_table :watches
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
