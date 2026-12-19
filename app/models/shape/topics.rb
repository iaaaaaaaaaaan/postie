# The shapes of a source by their topics, while a Shape::Judge looks at its events.
class Shape::Topics
  HALF = 0.5 # An event without a name that shares no more of its fields with the ones before is another kind of event.

  def initialize(source, every)
    @source, @every = source, every
    @shapes = { Shape::EVERY => nil } # no topic of its own
    @gone = {} # by topic, once all events are learned
  end

  # The event with a topic when it names none: the one of the events that it looks like, so that it lacks no field that
  # only others have.
  def place(one)
    return one if one.topic.present?

    look, likeness = looks.map { [ it, it.likeness(one.fields) ] }.max_by(&:last)
    look = new_look if look.nil? || likeness <= HALF
    one.with(topic: look&.topic.to_s)
  end

  def learn(one)
    @every.learn(one.fields, one.event, topic: self[one.topic])
    self[one.topic].learn(one.fields, one.event)
  end

  # What is gone from the events of a topic, { path: Shape::Gone }.
  def gone(name)
    @gone[name] ||= { **gone_from_every.select { |path, _| self[name].usual?(path) }, **gone_from(name) }
  end

  def gone_from_every = @gone_from_every ||= @every.gone

  # What one look of events without a name no longer has, another can have, since an event can get into either. So a field
  # of these is gone only when no event has it any more.
  def gone_from(name)
    self[name].named? ? self[name].gone : {}
  end

  # Whether these events have a field again that was gone from them. A shape that forgot it never had it since.
  def back?(name, path)
    !gone(name).key?(path) && (self[name].named? ? self[name] : @every).known.key?(path)
  end

  # Of the shapes that this look needed.
  def names = @shapes.compact.keys

  def save!(looked:)
    shapes.each { it.looked(looked) }.each(&:save!)
  end

  private
    # Of a topic that is one too many, postie keeps nothing, and so misses nothing there.
    def [](topic)
      @shapes.fetch(topic) { @shapes[topic] = @source.shapes.find_by(topic:) || (new_shape(topic) if room?) } || new_shape(topic)
    end

    def shapes = [ @every, *@shapes.values.compact ]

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
