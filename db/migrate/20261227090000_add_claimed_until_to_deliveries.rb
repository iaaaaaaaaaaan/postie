class AddClaimedUntilToDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :deliveries, :claimed_until, :datetime
  end
end
