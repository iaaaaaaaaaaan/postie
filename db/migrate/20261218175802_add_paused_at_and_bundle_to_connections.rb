class AddPausedAtAndBundleToConnections < ActiveRecord::Migration[8.1]
  def change
    change_table :connections, bulk: true do |t|
      t.datetime :paused_at
      t.integer :bundle_over
      t.integer :bundle_within, null: false, default: 60
    end
  end
end
