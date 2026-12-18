class AddGiveUpAtAndBundleAtToDeliveries < ActiveRecord::Migration[8.1]
  # The default gives a delivery that waits already its 3 days from now, and so does it for one that the version
  # before this one makes during the deploy.
  def change
    change_table :deliveries, bulk: true do |t|
      t.datetime :give_up_at, null: false, default: -> { "now() + interval '3 days'" }
      t.datetime :bundle_at
    end
  end
end
