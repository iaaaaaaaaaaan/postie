# Where the value of a lost field went: to a field that arrived when it left. A sender that renames something changes one
# name of the path, as in sender.login and actor.login, or keeps the last one, as in subscription and
# parent.subscription_details.subscription. A field that came at the same time by chance fits as well, so a move takes
# a sign: the same value, or the same name with the same fields around it.
class Shape::Move
  # Names that are no sign, since any object can have them.
  COMMON = %w[ id name title type url htmlurl key value text status state kind label description date createdat updatedat ]

  # Takes all fields that an event lacks, { path: Shape::Judge::Gone }, and their last values. Gives { old path: new path }.
  def self.all(gone, values, fields)
    moves = gone.to_h { |path, left| [ path, new(path, values[path], gone.keys, fields, left.arrived).to ] }.compact

    moves.select { |_, to| moves.values.one?(to) } # a first and a last name do not both go to one name
  end

  def initialize(path, value, gone, fields, arrived)
    @path, @value, @gone, @fields, @arrived = path, value, gone, fields, arrived
  end

  # Nil when no field fits, or several fit equally well.
  def to
    ranked = @arrived.group_by { rank(@path.split("."), it.split(".")) }.except(nil)
    best = ranked.transform_values { |paths| paths.select { same_value?(it) || same_name?(it) } }.reject { |_, paths| paths.empty? }.min_by(&:first)&.last
    return best&.first unless best&.many?

    same = best.select { same_value?(it) }
    same.first if same.one?
  end

  private
    # The lowest is the best. A field of each item can only go to another field of each item.
    def rank(from, to)
      items = to.count("*")
      return unless items == from.count("*") || from.exclude?("*") && items == 1

      shared = from.zip(to).take_while { |a, b| a == b }.size
      if from.size == to.size && from.zip(to).count { |a, b| a != b } == 1 then [ 0, items, -shared ]
      elsif from.last == to.last then [ 1, items, -shared ]
      end
    end

    # Many fields are true, or 1, or empty.
    def same_value?(to)
      case @value
      when String, Numeric then @value == @fields[to] && @value.to_s.length > 2
      when Array, Hash then @value.any? && @value == @fields[to]
      end
    end

    def same_name?(to)
      return same_fields?(@path, to) if [ Array, Hash ].any? { @value.is_a?(it) && @fields[to].is_a?(it) }
      return false unless name(@path) == name(to) && alike?(@fields[to])

      from, to = [ @path, to ].map { it.rpartition(".").first }
      from == to || same_fields?(from, to)
    end

    def alike?(other)
      @value.nil? || other.nil? || [ String, Numeric ].any? { @value.is_a?(it) && other.is_a?(it) } || [ @value, other ].all?(true | false)
    end

    # Whether the fields that left one object are those that arrived in another, when all of it left.
    def same_fields?(from, to)
      left, came = names_in(from, @gone), names_in(to, @arrived)
      both = left & came

      (both - COMMON).any? && (@gone.exclude?(from) || 2 * both.size >= (left | came).size)
    end

    # Of the fields right in an object, or in each item of a list.
    def names_in(path, paths)
      paths.filter_map { |inner| name(inner) if inner.start_with?("#{path}.") && inner.delete_prefix("#{path}.").match?(/\A(\*\.)?[^.*]+\z/) }.uniq
    end

    # The same for first_name and firstName.
    def name(path)
      path.rpartition(".").last.downcase.delete("_-")
    end
end
