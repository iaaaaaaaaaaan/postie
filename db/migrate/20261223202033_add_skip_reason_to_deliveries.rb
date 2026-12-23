class AddSkipReasonToDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :deliveries, :skip_reason, :text
  end
end
