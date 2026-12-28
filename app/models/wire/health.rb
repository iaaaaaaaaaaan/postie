# How one connection does: whether its deliveries get through, and its last hour in bars of five minutes.
class Wire::Health
  UNSENT = Delivery.statuses.keys - %w[ delivered ]
  BARS = 12
  BAR = 5.minutes

  Bar = Data.define(:delivered, :unsent) do
    def total = delivered + unsent
  end

  attr_reader :connection, :bars, :trouble, :backlog

  # The connections that wait for a person, or for another try. Every page counts them, so this leaves out what only the wire
  # shows: the last hour, how much each holds, and what is paused.
  def self.needy(project, troubles)
    troubles = troubles.index_by { it.connection.id }

    connections = project.connections
    connections.where(id: troubles.keys).or(connections.where(destination: Destination.down)).with_ends
      .map { new(it, [], troubles[it.id], 0) }.select { it.needy? && !it.connection.paused? }
  end

  def self.all(project, troubles)
    now = Time.current
    hour = project.deliveries.where(created_at: (now - BARS * BAR)..)
    age = "unixepoch(:now, 'subsec') - unixepoch(deliveries.created_at, 'subsec')"
    bar = Arel.sql(Delivery.sanitize_sql([ "#{BARS - 1} - CAST((#{age}) / #{BAR.to_i} AS INTEGER)", now: ]))
    delivered = hour.delivered.group(:connection_id, bar).count
    unsent = hour.where(status: UNSENT).group(:connection_id, bar).count
    backlogs = project.deliveries.pending.group(:connection_id).count
    troubles = troubles.index_by { it.connection.id }

    healths = project.connections.with_ends.map do |connection|
      bars = BARS.times.map do |index|
        place = [ connection.id, index ]
        Bar.new(delivered: delivered.fetch(place, 0), unsent: unsent.fetch(place, 0))
      end
      new(connection, bars, troubles[connection.id], backlogs.fetch(connection.id, 0))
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
