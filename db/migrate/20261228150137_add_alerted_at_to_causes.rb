class AddAlertedAtToCauses < ActiveRecord::Migration[8.1]
  def change
    add_column :causes, :alerted_at, :datetime
  end
end
