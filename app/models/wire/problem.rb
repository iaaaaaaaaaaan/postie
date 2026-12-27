# An unsettled cause on the wire, with how many deliveries failed for it and how many of them are on their way again. What
# waits for a paused connection is not on its way, and the row of that connection says so.
class Wire::Problem
  attr_reader :cause, :failed, :going, :newest
  delegate :target, to: :cause

  # Oldest first, which no new failure changes: a row that moves takes its button from under the pointer. The failures can leave
  # while a page is made of them, such as after a press on Send, so the first and the last one are read here too, by their IDs,
  # whatever became of them. Without the last one, somebody deleted them all.
  def self.all
    causes = Cause.unsettled.includes(:destination, connection: %i[ source destination ]).select(&:place)
    counts = Delivery.failed.or(Delivery.waiting).where(cause: causes).group(:cause_id, :status, :connection_id)
      .pluck(:cause_id, :status, :connection_id, Arel.sql("count(*)"), Arel.sql("min(deliveries.id)"), Arel.sql("max(deliveries.id)"))
    staying = Connection.staying.ids
    counts = counts.select { |_, _, connection_id| staying.include?(connection_id) }
    ends = Delivery.includes(:destination).where(id: counts.select { it.second == "failed" }.flat_map { it.last(2) }).index_by(&:id)

    causes.map { |cause|
      failed, going = %w[ failed pending ].map { |status| counts.select { it.first(2) == [ cause.id, status ] } }
      oldest, newest = ends.values_at(failed.map(&:fifth).min, failed.map(&:last).max)

      new(cause:, failed: newest ? failed.sum(&:fourth) : 0, failing: failed.map(&:third), oldest:, newest:, going: going.sum(&:fourth))
    }.select(&:state).sort_by { it.cause.id }
  end

  # The IDs in `failing` are those of the connections.
  def initialize(cause:, failed:, failing:, oldest:, newest:, going:)
    @cause, @failed, @failing, @oldest, @newest, @going = cause, failed, failing, oldest, newest, going
  end

  # Nil when it is over, and the next look for such causes will settle it, or when the rest waits for a paused connection.
  def state
    if failed.positive? then :failing
    elsif cause.outage? && target.down? && waiting.positive? then :down
    elsif going.positive? then :going
    end
  end

  # Whether this delivery is all that it is about.
  def only?(delivery)
    case state
    when :failing then failed == 1 && newest == delivery
    when :going then going == 1 && delivery.cause_id == cause.id && delivery.pending? && !delivery.connection.paused?
    end
  end

  def check
    return @check if defined? @check

    @check = cause.checks.includes(:user, :delivery).last
  end

  def checking? = check&.running?

  def obstacle
    return @obstacle if defined? @obstacle

    @obstacle = cause.obstacle
  end

  # What a person presses first to end it, :repair or :send. Nil while nothing in postie ends it, and while a check runs.
  def first_press
    return if state != :failing || checking?

    cause.first_press.then { it unless it == :send && obstacle }
  end

  # What failed again after a message of a check got through.
  def failed_since_check
    check&.arrived? ? cause.deliveries.failed.where(resent_at: check.created_at..).count : 0
  end

  # How many of its failures the server stopped for want of memory. More memory helps those, and nothing else.
  def out_of_memory
    @out_of_memory ||= cause.deliveries.failed.where(last_error: Transform::OUT_OF_MEMORY).count
  end

  # When the first of those that failed came in.
  def oldest_at
    (@oldest || newest).created_at
  end

  # The newest failure says best what is wrong now.
  def newest_attempt
    return @newest_attempt if defined? @newest_attempt

    @newest_attempt = newest&.attempts&.last
  end

  # What waits for a destination that is down, which no delivery of the cause is.
  def waiting
    @waiting ||= Delivery.waiting.where(connection: target.connections.staying).count
  end

  def connections
    @connections ||= Connection.where(id: @failing).order(:id).with_ends
  end
end
