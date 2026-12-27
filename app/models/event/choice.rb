# Events that a person chose to send again, and what that means at each connection. The page of it carries the deliveries
# as the person saw them, so whatever becomes of one meanwhile, nothing goes that the person did not choose.
class Event::Choice
  LIMIT = 5_000 # events, so that one click has an end
  TICKED = 250 # of them by hand, because those travel in the address of the next page, and servers stop reading one at 8 KB

  # lost      did not arrive, and goes as it is
  # unneeded  did not arrive either, and nobody needs it any more
  # skipped   the connection sent nothing, and gets to decide again
  # arrived   is there, and goes a second time
  # Each at the place `from` that it went to, and what goes again goes where its connection leads now.
  Part = Data.define(:connection, :from, :kind, :ids) do
    delegate :one?, to: :ids

    def to
      connection.destination
    end

    def moved?
      from != to
    end

    def stopped_by?(cause)
      cause.destination == to || (cause.connection.present? && cause_ids.include?(cause.id))
    end

    private
      def cause_ids
        Delivery.where(id: ids).distinct.pluck(:cause_id)
      end
  end
  KINDS = { "failed" => :lost, "dismissed" => :unneeded, "skipped" => :skipped, "delivered" => :arrived }

  attr_reader :events

  # A person who starts from one delivery picks that one.
  def initialize(events, picked: nil)
    @events = events.newest_first.limit(LIMIT).ids
    @picked = picked
  end

  # Grouped by what a person decides about one by one.
  def parts
    @parts ||= sendable.group_by { |connection_id, status, _, destination_id| [ connection_id, destination_id, KINDS.fetch(status) ] }.map { |(connection_id, destination_id, kind), rows|
      Part.new(connection: connections.fetch(connection_id), from: destinations[destination_id], kind:, ids: rows.map(&:third))
    }.sort_by { [ KINDS.values.uniq.index(it.kind), it.connection.name.downcase, it.connection.id, it.from.id ] }
  end

  # What did not arrive is why a person is here. All else is for the person to pick, unless there is only one thing to pick.
  def picked?(part)
    @picked ? part.ids.include?(@picked) : part.kind == :lost || parts.one?
  end

  # Those that wait for their turn or for their next try already.
  def waiting
    current.count { |_, status, _| status == "pending" }
  end

  # Events that are at no connection.
  def nowhere
    events.size - current.map(&:last).uniq.size
  end

  private
    def sendable
      current.reject { |_, status, _| status == "pending" }
    end

    def current
      @current ||= all.select { |connection_id, *| connections.key?(connection_id) }
    end

    def all
      @all ||= Delivery.newest.where(event_id: events).order(:id)
        .pluck(:connection_id, :status, :id, :destination_id, :event_id)
    end

    def connections
      @connections ||= Connection.where(id: all.map(&:first).uniq).with_ends.index_by(&:id)
    end

    def destinations
      @destinations ||= Destination.where(id: current.map(&:fourth)).index_by(&:id).tap { |there| there.default_proc = ->(_, id) { Destination.gone(id) } }
    end
end
