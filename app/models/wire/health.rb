# How one connection does: whether its deliveries get through, and its last hour in bars of five minutes.
class Wire::Health
  BARS = 12
  BAR = 5.minutes

  Bar = Data.define(:delivered, :unsent) do
    def total = delivered + unsent
  end

  attr_reader :connection, :bars, :trouble, :backlog

  # The connections that wait for a person, or for another try. Every page counts them, so this leaves out what only the wire
  # shows: the last hour, how much each holds, and what is paused.
  def self.needy(troubles)
    troubles = troubles.index_by { it.connection.id }

    Connection.where(id: troubles.keys).or(Connection.where(destination: Destination.down)).includes(:source, :destination)
      .map { new(it, [], troubles[it.id], Connection::Backlog::NONE) }.select { it.needy? && !it.connection.paused? }
  end

  def self.all(troubles)
    now = Time.current
    hour = Delivery.where(created_at: (now - BARS * BAR)..)
    bar = Arel.sql(Delivery.sanitize_sql([ "#{BARS - 1} - floor(extract(epoch FROM :now - deliveries.created_at) / #{BAR.to_i})::int", now: ]))
    counts = hour.group(:connection_id, bar, Delivery.arel_table[:status].eq("delivered")).count
    backlogs = Connection::Backlog.all
    troubles = troubles.index_by { it.connection.id }

    healths = Connection.includes(:source, :destination).map do |connection|
      bars = BARS.times.map do |index|
        Bar.new(delivered: counts.fetch([ connection.id, index, true ], 0), unsent: counts.fetch([ connection.id, index, false ], 0))
      end
      new(connection, bars, troubles[connection.id], backlogs[connection.id])
    end
    healths.sort_by { [ STATES.index(it.state), it.connection.name.downcase, it.connection.id ] }
  end

  # In these a connection waits for a person, or for another try. In all others it does well, also while it holds something.
  NEEDY = %i[ failing down retrying paused ]
  STATES = [ *NEEDY, *%i[ throttled catching_up in_line healthy quiet ] ]

  def initialize(connection, bars, trouble, backlog)
    @connection, @bars, @trouble, @backlog = connection, bars, trouble, backlog
  end

  def needy? = state.in?(NEEDY)

  def total
    bars.sum(&:total)
  end

  # Why all that it holds waits, or nil when each delivery goes as it comes, or only waits for a try of its own.
  def hold
    connection.wait(backlog)
  end

  def state
    return :failing if trouble&.failed.to_i.positive?

    connection.wait(backlog, retrying: trouble&.retrying.to_i) || (total.positive? ? :healthy : :quiet)
  end
end
