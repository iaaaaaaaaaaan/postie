# An unsettled cause on the wire, with how many deliveries failed for it and how many of them are on their way again. What
# waits for a paused connection is not on its way, and the row of that connection says so.
class Wire::Problem
  attr_reader :cause, :failed, :going
  delegate :target, to: :cause

  # How many sources a row names.
  NAMED = 3

  # Oldest first, which no new failure changes: a row that moves takes its button from under the pointer.
  def self.all
    causes = Cause.unsettled.includes(:destination, connection: %i[ source destination ]).to_a
    counts = Delivery.failed.or(Delivery.waiting).where(cause: causes).group(:cause_id, :status, :connection_id).count
      .group_by { |(cause_id, status, _), _| [ cause_id, status ] }.transform_values { |some| some.to_h { |(*, connection_id), count| [ connection_id, count ] } }

    causes.map { new(cause: it, failed: counts.fetch([ it.id, "failed" ], {}), going: counts.fetch([ it.id, "pending" ], {})) }
      .select(&:state).sort_by { it.cause.id }
  end

  # Both by the ID of the connection.
  def initialize(cause:, failed:, going:)
    @cause, @failed, @going, @failing = cause, failed.values.sum, going.values.sum, failed.keys
  end

  # Nil when it is over, and the next look for such causes will settle it, or when the rest waits for a paused connection.
  def state
    if failed.positive? then :failing
    elsif cause.outage? && target.down? && waiting.positive? then :down
    elsif going.positive? then :going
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

    if cause.repair_first? then :repair if cause.editable
    elsif obstacle.nil? then :send
    end
  end

  # What failed again after a message of a check got through.
  def failed_since_check
    check&.arrived? ? cause.deliveries.failed.where(resent_at: check.created_at..).count : 0
  end

  # How many of its failures the server stopped for want of memory. More memory helps those, and nothing else.
  def out_of_memory
    @out_of_memory ||= cause.deliveries.failed.where(last_error: Transform::OUT_OF_MEMORY).count
  end

  # The newest failure says best what is wrong now.
  def newest
    return @newest if defined? @newest

    @newest = cause.deliveries.failed.order(id: :desc).first
  end

  # When the first of those that failed came in.
  def oldest_at
    cause.deliveries.failed.order(:id).pick(:created_at)
  end

  def newest_attempt
    return @newest_attempt if defined? @newest_attempt

    @newest_attempt = newest&.attempts&.last
  end

  # What waits for a destination that is down, which no delivery of the cause is.
  def waiting
    @waiting ||= Delivery.waiting.where(connection: target.connections).count
  end

  def connections
    @connections ||= Connection.where(id: @failing).includes(:source, :destination).order(:id).to_a
  end
end
