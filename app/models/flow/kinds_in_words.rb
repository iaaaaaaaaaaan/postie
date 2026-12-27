# Which kinds of event pass a filter or take a case, as far as the events that the page has tell.
class Flow::KindsInWords
  Kind = Data.define(:topic, :hits, :size) do
    def whole?
      hits == size
    end
  end

  # The block says whether an event passes.
  def initialize(kinds, &passes)
    @kinds = kinds.map do |kind|
      Kind.new(topic: kind.topic, hits: kind.events.count(&passes), size: kind.events.size)
    end
  end

  def none?
    inside.empty?
  end

  # Whether the words are about one thing, so that a verb can agree with them.
  def one?
    none? || everything? || (names.one? && inside.first.whole? && inside.first.topic.present?)
  end

  def to_s
    if none?
      "nothing here"
    elsif everything?
      "everything here"
    else
      first, second, *more = names
      more.any? ? "#{first}, #{second} and #{more.size} more" : names.join(" and ")
    end
  end

  private
    def names
      inside.map { |kind| [ ("some" unless kind.whole?), kind.topic || nameless ].compact.join(" ") }
    end

    def inside
      @kinds.select { |kind| kind.hits.positive? }
    end

    def nameless
      @kinds.many? ? "other events" : "events"
    end

    def everything?
      @kinds.all?(&:whole?) && !(@kinds.one? && @kinds.first.topic)
    end
end
