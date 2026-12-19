# The shapes of a source by their topics, while a Shape::Judge goes through its events.
class Shape::Topics
  HALF = 0.5 # An event without a name that shares no more of its fields with the ones before is another kind of event.

  def initialize(source)
    @source = source
    @shapes = { Shape::EVERY => nil } # no topic of its own
  end

  # The event with a topic when it names none: the one of the events that it looks like, so that it lacks no field that
  # only others have.
  def place(one)
    return one if one.topic.present?

    look, likeness = looks.map { [ it, it.likeness(one.fields) ] }.max_by(&:last)
    look = new_look if look.nil? || likeness <= HALF
    one.with(topic: look&.topic.to_s)
  end

  # Of a topic that is one too many, postie keeps nothing, and so misses nothing there.
  def [](topic)
    @shapes.fetch(topic) { @shapes[topic] = @source.shapes.find_by(topic:) || (new_shape(topic) if room?) } || new_shape(topic)
  end

  def values_at(*topics) = topics.map { self[it] }

  def save!
    @shapes.each_value { it&.save! }
  end

  private
    def looks
      @looks ||= @source.shapes.unnamed.to_a.each { @shapes[it.topic] = it }
    end

    def new_look
      return if looks.size == Shape::LOOKS

      new_shape("#{Shape::UNNAMED}#{looks.size + 1}").tap { looks << @shapes[it.topic] = it }
    end

    def new_shape(topic) = Shape.new(source: @source, topic:)
    def room? = @source.shapes.count + @shapes.values.compact.count(&:new_record?) <= Shape::TOPICS
end
