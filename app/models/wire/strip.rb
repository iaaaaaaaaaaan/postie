# One connection on the wire: whether its deliveries get through, and its last hour in bars of five minutes.
class Wire::Strip
  BARS = 12
  BAR = 5.minutes

  Bar = Data.define(:delivered, :troubled, :unsent) do
    def total = delivered + troubled + unsent
  end

  attr_reader :connection, :bars, :trouble

  def self.all(troubles)
    now = Time.current
    hour = Delivery.where(created_at: (now - BARS * BAR)..)
    bar = Arel.sql(Delivery.sanitize_sql([ "#{BARS - 1} - floor(extract(epoch FROM :now - deliveries.created_at) / #{BAR.to_i})::int", now: ]))
    counts = hour.group(:connection_id, bar, :status).count
    retrying = hour.retrying.group(:connection_id, bar).count
    troubles = troubles.index_by { it.connection.id }

    strips = Connection.includes(:source, :destination).map do |connection|
      bars = BARS.times.map do |index|
        of = ->(status) { counts.fetch([ connection.id, index, status ], 0) }
        tried = retrying.fetch([ connection.id, index ], 0)
        Bar.new(delivered: of["delivered"], troubled: of["failed"] + tried, unsent: of["skipped"] + of["pending"] - tried)
      end
      new(connection, bars, troubles[connection.id])
    end
    strips.sort_by { [ HEALTHS.index(it.health), -it.trouble&.count.to_i, it.connection.name.downcase, it.connection.id ] }
  end

  HEALTHS = %i[ failing retrying healthy quiet ]

  def initialize(connection, bars, trouble)
    @connection, @bars, @trouble = connection, bars, trouble
  end

  def total
    bars.sum(&:total)
  end

  def health
    if trouble
      trouble.health
    else
      total.positive? ? :healthy : :quiet
    end
  end
end
