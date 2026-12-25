# What needs a person on the wire, a row each, in the order in which it does: what failed, what is tried again, the fields
# that are gone, what postie refused, and what is paused. What was settled a short time ago answers at the place that it had.
# The navigation counts what stands here, so it never sends a person to the wire for something that is not there.
class Wire::Needs
  # More of them would push the events off the first screen, so the others are links.
  ROWS = 5

  # The guide of a first run speaks for the delivery `guided`, from its failure until it arrived: a row for that one alone would say
  # it again, but one for more of them can send them all.
  def initialize(problems: [], recoveries: [], watches: [], healths: [], resumed: [], shapes: [], refusals: [], guided: nil)
    @problems, @recoveries, @watches, @healths, @resumed, @shapes, @refusals, @guided = problems, recoveries, watches, healths, resumed, shapes, refusals, guided
    @staying = []
  end

  # Those that the block chooses have a row, however many come before them. Returns them.
  def keep(&)
    all.select(&).tap { @staying |= it }
  end

  # Gives the row of a person who is in it, once it needs nobody, the place that it had.
  def put(over, at:)
    @over, @at = over, at
  end

  def rows
    @rows ||= begin
      room = ROWS - @staying.size - (@over ? 1 : 0)
      rows = all & [ *(all - @staying).first([ room, 0 ].max), *@staying ]
      @over ? rows.insert(@at.clamp(0, rows.size), @over) : rows
    end
  end

  # The others that need somebody, without what only answers.
  def more
    @more ||= all - rows - @recoveries - @resumed
  end

  # The first that failed and that a person can end from here. Its button is what to do now.
  def lead
    return @lead if defined? @lead

    @lead = rows.grep(Wire::Problem).find(&:first_press)
  end

  # How many there are of each kind, the loudest first. Only of what has a row, or the guide.
  def counts
    {
      failed: @problems.select { it.state == :failing }.sum(&:failed),
      unreadable: @watches.size,
      retrying: held.sum { it.trouble&.retrying.to_i },
      down: held.select { it.state == :down }.uniq { it.connection.destination }.size,
      gone: @shapes.sum { it.gone.size }
    }
  end

  private
    # Oldest first within each, which nothing new changes: a row that moves takes its button from under the pointer.
    def all
      @all ||= begin
        problems = @problems.reject { told?(it.cause, { failing: it.failed, going: it.going }[it.state]) }
        recoveries = @recoveries.reject { told?(it.cause, it.arrived) }
        down, failed = [ *problems, *recoveries ].sort_by { it.cause.id }.partition { it.is_a?(Wire::Recovery) ? it.back : it.state == :down }
        paused, waiting = @healths.select(&:needy?).partition { it.connection.paused? }

        [ *failed, *@watches, *down, *uncovered(waiting), *@shapes, *@refusals, *[ *paused, *@resumed ].sort_by { it.connection.id } ]
      end
    end

    def told?(cause, count) = cause.id == @guided&.cause_id && count == 1

    # The connections whose deliveries wait for another try. The row of a cause can speak for them, see #uncovered.
    def held
      @healths.select { it.state.in?(%i[ down retrying ]) }
    end

    # The connections that no cause speaks for, and no guide. A cause does for what failed, for what a person sent again after
    # that, and for a destination that is down while something waits for it.
    def uncovered(healths)
      down = @problems.select { it.state == :down }.map(&:target)
      again = Delivery.retrying.where(cause: @problems.map(&:cause)).group(:connection_id).count

      healths.reject do |health|
        case health.state
        when :failing then true
        when :down then health.connection.destination.in?(down)
        when :retrying then health.trouble.retrying.in?([ again[health.connection.id], (1 if @guided&.state == :retrying && health.connection.id == @guided.connection_id) ])
        end
      end
    end
end
