class AddNextAttemptAtAndGiveUpAtToDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :deliveries, :next_attempt_at, :datetime
    add_column :deliveries, :give_up_at, :datetime

    up_only do
      execute "UPDATE deliveries SET next_attempt_at = created_at, give_up_at = created_at + interval '3 hours'"
    end
    change_column_null :deliveries, :next_attempt_at, false
    change_column_null :deliveries, :give_up_at, false
    add_index :deliveries, :next_attempt_at, where: "status = 'pending'"
  end
end
