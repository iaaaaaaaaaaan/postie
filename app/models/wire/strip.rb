# One connection on the wire: whether its deliveries get through, and its last hour in bars of five minutes.
class Wire::Strip
  BARS = 12
  BAR = 5.minutes

  Bar = Data.define(:delivered, :troubled, :unsent) do
    def total = delivered + troubled + unsent
  end

  attr_reader :connection, :bars, :trouble, :held

  def self.all(troubles)
    now = Time.current
    hour = Delivery.where(created_at: (now - BARS * BAR)..)
    bar = Arel.sql(Delivery.sanitize_sql([ "#{BARS - 1} - floor(extract(epoch FROM :now - deliveries.created_at) / #{BAR.to_i})::int", now: ]))
    counts = hour.group(:connection_id, bar, :status).count
    retrying = hour.retrying.group(:connection_id, bar).count
    held = Delivery.pending.group(:connection_id).count
    troubles = troubles.index_by { it.connection.id }

    strips = Connection.includes(:source, :destination).map do |connection|
      bars = BARS.times.map do |index|
        of = ->(status) { counts.fetch([ connection.id, index, status ], 0) }
        tried = retrying.fetch([ connection.id, index ], 0)
        Bar.new(delivered: of["delivered"], troubled: of["failed"] + tried, unsent: of["skipped"] + of["pending"] - tried)
      end
      new(connection, bars, troubles[connection.id], held.fetch(connection.id, 0))
    end
    strips.sort_by { [ HEALTHS.index(it.health), -it.trouble&.count.to_i, it.connection.name.downcase, it.connection.id ] }
  end

  # What failed needs a person, and then comes what does not get through, what waits, and what does well.
  HEALTHS = %i[ failing down retrying paused throttled catching_up in_line healthy quiet ]

  def initialize(connection, bars, trouble, held)
    @connection, @bars, @trouble, @held = connection, bars, trouble, held
  end

  def total
    bars.sum(&:total)
  end

  # Why all that it holds waits, or nil when each delivery goes as it comes, or only waits for a try of its own.
  def hold
    return @hold if defined?(@hold)

    @hold = connection.hold || (:in_line if connection.in_line?(held))
  end

  def health
    if trouble && (trouble.failed.positive? || hold.nil? || hold == :in_line)
      trouble.health
    else
      hold || (total.positive? ? :healthy : :quiet)
    end
  end
end
