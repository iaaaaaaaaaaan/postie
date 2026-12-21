class AddCauseAndResendToDeliveries < ActiveRecord::Migration[8.1]
  def change
    change_table :deliveries, bulk: true do |t|
      t.bigint :cause_id
      t.bigint :resend_of_id
      t.datetime :resent_at
      t.bigint :resent_by_id
      t.datetime :dismissed_at
      t.bigint :dismissed_by_id
    end

    add_foreign_key :deliveries, :causes, on_delete: :nullify
    add_foreign_key :deliveries, :deliveries, column: :resend_of_id, on_delete: :cascade
    add_foreign_key :deliveries, :users, column: :resent_by_id, on_delete: :nullify
    add_foreign_key :deliveries, :users, column: :dismissed_by_id, on_delete: :nullify

    add_index :deliveries, %i[ cause_id status id ], where: "cause_id IS NOT NULL"
    add_index :deliveries, :resend_of_id, unique: true, where: "resend_of_id IS NOT NULL"

    # A person can send an event again through the same connection.
    remove_index :deliveries, %i[ event_id connection_id ], unique: true
    add_index :deliveries, %i[ event_id connection_id ], unique: true, where: "resend_of_id IS NULL"
    add_index :deliveries, %i[ event_id id ]
  end
end
