class AddAlertedAtToLostFields < ActiveRecord::Migration[8.1]
  def change
    add_column :lost_fields, :alerted_at, :datetime
  end
end
