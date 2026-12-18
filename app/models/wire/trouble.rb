# A connection whose deliveries fail or are tried again, with the newest event that this happened to. Nothing in
# postie settles a failed delivery, so each one counts for a week.
class Wire::Trouble < Data.define(:connection, :failed, :retrying, :event_id)
  FAILED_FOR = 7.days

  class << self
    def all
      failed = facts_of Delivery.failed.where(created_at: FAILED_FOR.ago..)
      retrying = facts_of Delivery.retrying

      Connection.includes(:source, :destination).where(id: failed.keys | retrying.keys).map { |connection|
        failures, tries = failed[connection.id], retrying[connection.id]
        new(connection:, failed: failures&.first.to_i, retrying: tries&.first.to_i, event_id: (failures || tries).last)
      }.sort_by { [ -it.failed, -it.retrying, it.connection.id ] }
    end

    private
      def facts_of(deliveries)
        deliveries.group(:connection_id).pluck(:connection_id, Arel.sql("count(*)"), Arel.sql("max(event_id)")).to_h { |id, *facts| [ id, facts ] }
      end
  end

  def health
    failed.positive? ? :failing : :retrying
  end

  def count
    failed.positive? ? failed : retrying
  end

  def delivery
    Delivery.includes(:last_attempt).find_by(connection:, event_id:)
  end
end
