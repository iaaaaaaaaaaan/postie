# What needs a person on the wire, a row each, in the order in which it does: that postie sends nothing, what failed,
# what is tried again, the fields that are gone, what postie refused, and what is paused. What was settled a short time
# ago answers at the place that it had. The navigation counts what stands here, so it never sends a person to the wire
# for something that is not there.
class Wire::Needs
  # More of them would push the events off the first screen, so the others are links.
  ROWS = 5

  # The guide of a first run speaks for the delivery `guided`, from its failure until it arrived: a row for that one alone would say
  # it again, but one for more of them can send them all.
  def initialize(
    standstill: nil,
    problems: [],
    recoveries: [],
    healths: [],
    resumed: [],
    lost_fields: [],
    refusals: [],
    guided: nil
  )
    @standstill, @problems, @healths = standstill, problems, healths
    @lost_fields, @refusals, @guided = lost_fields, refusals, guided
    # While postie sends nothing, nothing does well.
    @recoveries, @resumed = standstill ? [ [], [] ] : [ recoveries, resumed ]
    @staying = []
  end

  # Those that the block chooses have a row, however many come before them.
  def keep(&)
    @staying = all.select(&)
  end

  def rows
    @rows ||= all & [ *(all - @staying).first(ROWS - @staying.size), *@staying ]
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
      waiting: @standstill&.waiting.to_i,
      failed: @problems.select { it.state == :failing }.sum(&:failed),
      retrying: held.sum { it.trouble&.retrying.to_i },
      down: held.select { it.state == :down }.uniq { it.connection.destination }.size,
      gone: @lost_fields.flat_map { |lost| lost.fields.map { [ lost.connection.source_id, it.path ] } }.uniq.size # each once, however many messages miss it
    }
  end

  private
    # Oldest first within each, which nothing new changes: a row that moves takes its button from under the pointer.
    def all
      @all ||= begin
        untold = [ *@problems, *@recoveries ].reject { @guided && it.only?(@guided) }
        down, failed = untold.sort_by { it.cause.id }.partition { it.is_a?(Wire::Recovery) ? it.back : it.state == :down }
        paused, waiting = @healths.select(&:needy?).partition { it.connection.paused? }

        [ *@standstill, *failed, *down, *uncovered(waiting), *@lost_fields, *@refusals, *[ *paused, *@resumed ].sort_by { it.connection.id } ]
      end
    end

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
