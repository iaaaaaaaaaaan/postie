# Concurrently, because a lock on deliveries would hold up the webhooks that arrive during a deploy.
class IndexDeliveriesByCause < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    index %i[ cause_id status id ], where: "cause_id IS NOT NULL", name: "index_deliveries_by_cause"
    index :created_at, where: "status = 'failed' AND cause_id IS NULL", name: "index_deliveries_without_cause"
    index :resend_of_id, where: "resend_of_id IS NOT NULL", unique: true, name: "index_deliveries_on_resend_of_id"

    # A person can send an event again through the same connection.
    index %i[ event_id id ], name: "index_deliveries_on_event_id_and_id"
    index %i[ event_id connection_id ], where: "resend_of_id IS NULL", unique: true, name: "index_first_deliveries_on_event_id_and_connection_id"
    unindex "index_deliveries_on_event_id_and_connection_id"
  end

  def down
    execute "DELETE FROM deliveries WHERE resend_of_id IS NOT NULL"
    index %i[ event_id connection_id ], unique: true, name: "index_deliveries_on_event_id_and_connection_id"

    unindex "index_first_deliveries_on_event_id_and_connection_id"
    unindex "index_deliveries_on_event_id_and_id"
    unindex "index_deliveries_on_resend_of_id"
    unindex "index_deliveries_without_cause"
    unindex "index_deliveries_by_cause"
  end

  private
    # A deploy that stops here leaves a broken index behind, so the next one builds it anew.
    def index(columns, name:, **options)
      unindex name
      add_index :deliveries, columns, name:, algorithm: :concurrently, **options
    end

    def unindex(name)
      remove_index :deliveries, name:, if_exists: true, algorithm: :concurrently
    end
end
