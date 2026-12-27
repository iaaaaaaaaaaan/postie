class MoveDeletesAtFromChanges < ActiveRecord::Migration[8.1]
  # remove_column copies the table and drops the old one, and what belongs to its rows goes with that.
  def up
    %i[ sources destinations connections ].each { |table| add_column table, :deletes_at, :datetime }

    remove_index :changes, :deletes_at
    execute "ALTER TABLE changes DROP COLUMN deletes_at"
  end

  def down
    add_column :changes, :deletes_at, :datetime
    add_index :changes, :deletes_at, where: "deletes_at IS NOT NULL"

    %i[ sources destinations connections ].each { |table| execute "ALTER TABLE #{table} DROP COLUMN deletes_at" }
  end
end
