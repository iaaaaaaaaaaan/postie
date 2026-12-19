# Where the value of a lost field went: one of the fields that arrived when it left. A sender that renames something
# changes one name of the path, as in sender.login and actor.login, or keeps the last one, as in subscription and
# parent.subscription_details.subscription.
module Shape::Move
  # Nil when no field fits, or several fit equally well.
  def self.of(path, value, fields, arrived)
    ranked = arrived.select { alike?(value, fields[it]) }.group_by { rank(path.split("."), it.split(".")) }.except(nil)
    best = ranked.min_by(&:first)&.last
    return best&.sole if best.nil? || best.one?

    same = best.select { fields[it] == value }
    same.sole if same.one?
  end

  class << self
    private
      def alike?(value, other)
        value.nil? || other.nil? || [ String, Numeric, Array, Hash ].find { value.is_a?(it) } == [ String, Numeric, Array, Hash ].find { other.is_a?(it) }
      end

      # The lowest is the best. A field of each item can only go to another field of each item.
      def rank(from, to)
        items = to.count("*")
        return unless items == from.count("*") || from.exclude?("*") && items == 1

        shared = from.zip(to).take_while { |a, b| a == b }.size
        if from.size == to.size && from.zip(to).count { |a, b| a != b } == 1 then [ 0, items, -shared ]
        elsif from.last == to.last then [ 1, items, -shared ]
        end
      end
  end
end
