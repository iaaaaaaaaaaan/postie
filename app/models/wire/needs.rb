# What needs a person on the wire, a row each, in the order in which it does: what failed, what is tried again, the fields
# that are gone, what postie refused, and what is paused. What was settled a short time ago answers at the place that it had.
class Wire::Needs
  # More of them would push the events off the first screen, so the others are links.
  ROWS = 5

  # The chosen cause has a row, however many come before it.
  def initialize(problems: [], recoveries: [], watches: [], healths: [], resumed: [], shapes: [], refusals: [], chosen: nil)
    @problems, @recoveries, @watches, @resumed, @shapes, @refusals, @chosen = problems, recoveries, watches, resumed, shapes, refusals, chosen
    paused, others = healths.partition { it.connection.paused? }
    @paused = (paused + resumed).sort_by { it.connection.id }
    @retrying = uncovered(others)
  end

  def rows
    @rows ||= all.include?(chosen_row) ? all & [ *(all - [ chosen_row ]).first(ROWS - 1), chosen_row ] : all.first(ROWS)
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

  private
    # Oldest first within each, which nothing new changes: a row that moves takes its button from under the pointer.
    def all
      @all ||= begin
        down, failed = [ *@problems, *@recoveries ].sort_by { it.cause.id }.partition { it.is_a?(Wire::Recovery) ? it.back : it.state == :down }

        [ *failed, *@watches, *down, *@retrying, *@shapes, *@refusals, *@paused ]
      end
    end

    def chosen_row
      @chosen_row ||= [ *@problems, *@recoveries ].find { it.cause == @chosen }
    end

    # The connections that no cause speaks for. One does for what failed, for what a person sent again after that, and for a
    # destination that is down while something waits for it.
    def uncovered(healths)
      down = @problems.select { it.state == :down }.map(&:target)
      again = Delivery.retrying.where(cause: @problems.map(&:cause)).group(:connection_id).count

      healths.select(&:needy?).reject do |health|
        case health.state
        when :failing then true
        when :down then health.connection.destination.in?(down)
        when :retrying then again[health.connection.id] == health.trouble.retrying
        end
      end
    end
end
