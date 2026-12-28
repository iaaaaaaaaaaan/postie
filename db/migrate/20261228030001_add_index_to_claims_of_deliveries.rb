class AddIndexToClaimsOfDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_index :deliveries, :claimed_until, where: "claimed_until IS NOT NULL"
  end
end
