# No foreign keys: a delivery says where it went after that destination is gone, and one that is on its way must not wait for
# somebody who is deleting it.
class AddDestinationToDeliveriesAndAttempts < ActiveRecord::Migration[8.1]
  disable_ddl_transaction! # postie goes on while this fills its deliveries

  class Delivery < ActiveRecord::Base; end

  # Where a delivery went before this is where its connection leads now, as far as postie can tell.
  def up
    add_column :deliveries, :destination_id, :bigint, if_not_exists: true
    add_column :attempts, :destination_id, :bigint, if_not_exists: true

    Delivery.in_batches(of: 10_000, use_ranges: true).update_all <<~SQL
      destination_id = (SELECT connections.destination_id FROM connections WHERE connections.id = deliveries.connection_id)
    SQL
  end

  def down
    remove_column :deliveries, :destination_id
    remove_column :attempts, :destination_id
  end
end
