# Concurrently, because a lock on deliveries would hold up the webhooks that arrive during a deploy.
class IndexDeliveriesInLine < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    index %i[ connection_id id ], where: "status = 'pending'", name: "index_deliveries_in_line"
    index %i[ connection_id delivered_at ], name: "index_deliveries_on_connection_id_and_delivered_at"
  end

  def down
    unindex "index_deliveries_in_line"
    unindex "index_deliveries_on_connection_id_and_delivered_at"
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
