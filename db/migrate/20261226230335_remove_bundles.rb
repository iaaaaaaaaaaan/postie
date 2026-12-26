# Each event goes out as a message of its own. What waited for the rest of a burst is due now, and of a burst only the first
# delivery had a job. So the line of its destination starts, for which Delivery.recover brings a job, and sends one after another.
# The change log forgets the setting.
class RemoveBundles < ActiveRecord::Migration[8.1]
  GONE = %w[ bundle_over bundle_within ]

  def up
    execute <<~SQL
      UPDATE destinations SET next_turn_at = now() WHERE next_turn_at IS NULL AND id IN (
        SELECT connections.destination_id FROM deliveries JOIN connections ON connections.id = deliveries.connection_id
        WHERE deliveries.status = 'pending' AND deliveries.bundle_at IS NOT NULL
      )
    SQL
    execute "UPDATE deliveries SET next_attempt_at = now() WHERE status = 'pending' AND bundle_at IS NOT NULL"

    Change.where(subject_type: "Connection").find_each do |change|
      stays = change.aspects.reject { it.name.in?(GONE) }
      next if stays.size == change.aspects.size

      stays.empty? ? change.delete : change.update_columns(aspects: stays)
    end

    remove_index :deliveries, %i[ connection_id delivered_at ]
    remove_column :deliveries, :bundle_at
    remove_columns :connections, *GONE
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
