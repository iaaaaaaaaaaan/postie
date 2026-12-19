# Where the fields that are gone went: to fields that came when they left. One that came by chance can fit as well, and a
# message with the value of another field is worse than one with a gap. So postie names a place only for two signs:
#
#   the place   It is the only new field that fits: with the same name, in an object that has the fields around it as
#               well, or else with another name in the same object, where nothing else of its type came.
#   the values  Those of several events fit the ones from before.
class Shape::Move
  # Names that are no sign, since any object can have them.
  COMMON = %w[ id name title type url htmlurl key value text status state kind label description date createdat updatedat ]
  EARLIER = /\A(previous|prev|old|former|last|original|before)(?![a-z])/i # starts a name for what it was, and not for what it is
  FEW = 5 # values from before, of which nobody can say what others look like
  ALIKE = 10 # times as large. A hundred is cents for euros, and a thousand is milliseconds for seconds.

  # Takes the fields that are gone, { path: Shape::Gone }, and the fields of some events, of which some have the old places
  # and some the new ones. Gives { old path: new path }.
  def self.all(gone, events)
    found = gone.group_by { |_, left| left.arrived }.map { |arrived, some| [ new(gone.keys, arrived, events), some.map(&:first) ] }
    places = found.flat_map { |move, paths| paths.filter_map { |path| move.place(path)&.then { |to| [ path, to, move ] } } }
    taken = places.map(&:second).tally

    places.filter_map { |path, to, move| [ path, to ] if taken[to] == 1 && move.agree?(path, to) }.to_h # a first and a last name do not both go to one name
  end

  def initialize(gone, arrived, events)
    @gone, @events, @values = gone, events, {}
    @gone_in, @arrived_in = [ gone, arrived ].map { |paths| paths.group_by { object(it) } }
    @arrived_by_name = arrived.group_by { name(it) }
  end

  def place(path)
    fitting = @arrived_by_name.fetch(name(path), []).select { named_alike?(path, it) && placed_alike?(object(path), object(it)) }
    fitting = @arrived_in.fetch(object(path), []).select { same_type?(path, it) } if fitting.empty?

    fitting.sole if fitting.one? && (fitting.sole.split(".") - path.split(".")).grep(EARLIER).empty?
  end

  # Whether the values at two places can be those of one field. An object agrees when its fields do.
  def agree?(from, to)
    old, new = values(from), values(to)
    return false unless type(old) && type(old) == type(new)

    shared = names_in(@gone_in, from) & names_in(@arrived_in, to)
    return placed_alike?(from, to) && shared.all? { |name| agree_in?(from, to, name) } if shared.any?

    seen = new.count { old.include?(it) }
    2 * seen >= new.size && telling?(new) || named_alike?(from, to) && (seen.positive? || similar?(old, new))
  end

  private
    def object(path) = path.rpartition(".").first

    # The same for first_name and firstName.
    def name(path) = path.rpartition(".").last.downcase.delete("_-")

    def named_alike?(from, to)
      name(from) == name(to) && from.count("*") == to.count("*")
    end

    # Whether the fields that left one object are those that arrived in another, when all of it left.
    def placed_alike?(from, to)
      return true if from == to

      left, came = names_in(@gone_in, from), names_in(@arrived_in, to)
      both = left & came

      (both - COMMON).any? && (@gone.exclude?(from) || 2 * both.size >= (left | came).size)
    end

    # The names of the fields right in an object, or in each item of a list.
    def names_in(paths, object)
      fields_in(paths, object).map { name(it) }.uniq
    end

    def fields_in(paths, object)
      paths.values_at(object, "#{object}.*").compact.flatten.reject { it.end_with?("*") }
    end

    # Of the fields with this name in both objects. One without a value says nothing.
    def agree_in?(from, to, name)
      inner, other = [ [ @gone_in, from ], [ @arrived_in, to ] ].map { |paths, object| fields_in(paths, object).find { name(it) == name } }

      values(inner).empty? || values(other).empty? || agree?(inner, other)
    end

    def values(path)
      @values[path] ||= @events.filter_map { it[path] unless it[path].nil? || it[path] == "" }
    end

    def same_type?(from, to)
      type(values(from)) == type(values(to))
    end

    # Nil for values of several types, or of none.
    def type(values)
      types = values.map do |value|
        case value
        when true, false then :boolean
        when Numeric then :number
        else value.class
        end
      end

      types.first if types.uniq.one?
    end

    # Values that are no sign by themselves, since many fields are true, or 1.
    def telling?(values)
      values.any? { it.to_s.length > 2 && !it.in?([ true, false ]) }
    end

    # Whether values that never came before can be of the same field. People and branches come again, so others are a sign
    # against it. Orders and amounts do not, and then numbers of the same size and texts of the same form fit.
    def similar?(old, new)
      return false if old.size < FEW || repeated?(old) || repeated?(new) || form(old) != form(new)

      middles = [ old, new ].map { |values| values.filter_map { Float(it, exception: false) }.sort.then { it[it.size / 2] } }
      middles.any?(nil) || middles.any?(&:zero?) || middles.reduce(:/).between?(1.fdiv(ALIKE), ALIKE)
    end

    def repeated?(values)
      values.size > 2 && 2 * values.uniq.size <= values.size
    end

    # What most of them look like.
    def form(values)
      forms = values.map do |value|
        case value.to_s
        when /\A-?\d+(\.\d+)?\z/ then :number
        when /\A\d{4}-\d\d-\d\d/ then :time
        when /\A\S+@\S+\.\S+\z/ then :address
        when %r{\A\w+://} then :url
        end
      end

      forms.tally.max_by(&:last).first
    end
end
