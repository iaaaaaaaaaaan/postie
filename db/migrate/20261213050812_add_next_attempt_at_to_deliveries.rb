class AddNextAttemptAtToDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :deliveries, :next_attempt_at, :datetime

    up_only do
      execute "UPDATE deliveries SET next_attempt_at = created_at"
    end
    change_column_null :deliveries, :next_attempt_at, false
    add_index :deliveries, :next_attempt_at, where: "status = 'pending'"
  end
end
