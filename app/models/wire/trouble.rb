# A connection whose deliveries fail or are tried again, with the newest one that is tried again. That one is read here and not
# when its row is drawn, because its event can go while a page is made.
class Wire::Trouble < Data.define(:connection, :failed, :retrying, :delivery)
  class << self
    def all(project)
      failed = project.deliveries.failed.group(:connection_id).count
      facts = project.deliveries.retrying.group(:connection_id)
        .pluck(:connection_id, Arel.sql("count(*)"), Arel.sql("max(deliveries.id)"))
      retrying = facts.to_h { |id, count, last| [ id, [ count, last ] ] }
      newest = Delivery.where(id: retrying.values.map(&:last)).index_by(&:id)

      Connection.where(id: failed.keys | retrying.keys).with_ends.map { |connection|
        count, last = retrying[connection.id]
        new(connection:, failed: failed.fetch(connection.id, 0), retrying: newest.key?(last) ? count : 0, delivery: newest[last])
      }.reject { it.count.zero? }.sort_by { [ -it.failed, -it.retrying, it.connection.id ] }
    end
  end

  def health
    failed.positive? ? :failing : :retrying
  end

  def count
    failed.positive? ? failed : retrying
  end
end
