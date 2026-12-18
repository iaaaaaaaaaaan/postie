# No foreign keys: an event says how it came after the old URL or secret is gone.
class AddOldCredentialsToEventsAndRefusedRequests < ActiveRecord::Migration[8.1]
  def change
    change_table :events, bulk: true do |t|
      t.bigint :old_url_id
      t.bigint :old_secret_id
      t.index :old_url_id, where: "old_url_id IS NOT NULL"
      t.index :old_secret_id, where: "old_secret_id IS NOT NULL"
    end

    add_column :refused_requests, :old_url_id, :bigint
  end
end
