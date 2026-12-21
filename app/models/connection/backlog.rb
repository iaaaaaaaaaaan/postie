# The pending deliveries of a connection: how many, and when the burst goes out that gathers, if one does.
class Connection::Backlog < Data.define(:count, :burst_at)
  NONE = new(count: 0, burst_at: nil)

  # By the ID of the connection.
  def self.all(deliveries = Delivery.all)
    burst_at = Delivery.sanitize_sql([ "min(bundle_at) FILTER (WHERE bundle_at >= ?)", Time.current ])
    facts = deliveries.pending.group(:connection_id).pluck(:connection_id, Arel.sql("count(*)"), Arel.sql(burst_at))

    facts.to_h { |id, count, burst_at| [ id, new(count:, burst_at:) ] }.tap { it.default = NONE }
  end

  def any? = count.positive?
end
