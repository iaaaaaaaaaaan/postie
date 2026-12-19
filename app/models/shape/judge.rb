# Looks at each new event of a source once, in their order, and finds the connections that read a field which the sender
# stopped sending. It runs in a job of its own, after the fact, and neither locks nor writes a delivery or an event.
class Shape::Judge
  EVENTS = 500 # at a time. Of a source that has more, postie looks at the newest.
  SLICE = 20
  LARGEST = 512.kilobytes
  SETTLED = 5.seconds # An event gets its id before it is stored, so others can still come before one that is younger.
  LOOKED_BACK = 100

  # A field that an event lacks: the id and the time of the first event without it, and the fields that are as new as that.
  Gone = Data.define(:since, :since_at, :arrived)

  def initialize(source)
    @source = source
    @last_values = {}
  end

  def judge
    @source.shapes.find_or_create_by!(topic: Shape::EVERY)

    Shape.transaction do
      @every = @source.shapes.lock("FOR UPDATE SKIP LOCKED").find_by(topic: Shape::EVERY)
      next unless @every && newest = newest_event

      @topics = {}
      losses = @source.connections.includes(:destination, :lost_fields, :versions).order(:id).map { Shape::Losses.new(it, self) }
      newest_of(@every.last_event_id + 1..newest).each_slice(SLICE) do |ids|
        lacking = seen(ids).each_with_object([]) do |one, before|
          gone = learn(one)
          before.each { |other, lost| lost.delete_if { |path, _| back?(path, one, [ other.topic ]) } }
          losses.each { |each| each.forget { |path, topics| back?(path, one, topics) } }
          before << [ one, gone ]
        end
        losses.each { it.add(lacking) }
      end
      @every.last_event_id = newest # also when postie judges none of them, so that it looks at each once
      [ @every, *@topics.values ].compact.each(&:save!)
      losses.each(&:save)
    end
  end

  # Gives the events from the first one without these fields to this one, with the fields that each lacks. When they came,
  # nobody could know that the fields were gone.
  def earlier(one, gone)
    newest_of(gone.values.map(&:since).min...one.event.id).each_slice(SLICE) do |ids|
      yield seen(ids).map { |other| [ other, gone.select { |path, _| usual?(path, other.topic) && other.fields.lack?(path) } ] }
    end
  end

  # What was in these fields when an event last had them, and rather a few events earlier than an empty text.
  def last_values(paths, before:)
    unknown = paths - @last_values.keys
    events.where(id: ...before).newest_first.limit(unknown.any? ? EVENTS : 0).ids.each_slice(SLICE).with_index(1) do |ids, n|
      seen(ids).reverse_each { |one| unknown.each { |path| @last_values[path] = one.fields[path] if @last_values[path].blank? && one.fields.include?(path) } }
      break if unknown.all? { @last_values[it].present? || @last_values.key?(it) && n * SLICE >= LOOKED_BACK }
    end

    paths.index_with { @last_values[it] }
  end

  private
    # Without the samples that a person sends from postie, which have only some of the fields, the repeats of a webhook, which
    # say nothing new, and the requests that were let in after they were refused, which can be older than they seem.
    def events
      @source.events.where(refused_at: nil, repeat_of_id: nil).where("octet_length(body) <= ?", LARGEST).where("headers->>'user-agent' IS DISTINCT FROM 'postie'")
    end

    def newest_event
      @source.events.where(id: @every.last_event_id + 1.., created_at: ..SETTLED.ago).maximum(:id)
    end

    # The ids of the newest of these events, in their order.
    def newest_of(range)
      events.where(id: range).newest_first.limit(EVENTS).ids.reverse
    end

    def seen(ids)
      @source.events.where(id: ids).order(:id).filter_map do |event|
        Thread.pass # to a delivery in another thread of this process
        Shape::Seen.of(event)
      end
    end

    def learn(one)
      topic = topic(one.topic)

      { **gone_from(@every, one, topic:), **(topic ? gone_from(topic, one) : {}) }
    end

    def gone_from(shape, one, topic: nil)
      paths = shape.learn(one.fields, one.event, topic:)
      return {} if paths.empty?

      fields = shape.known.slice(*paths)
      newest = one.fields.paths.group_by { shape.known[it]&.from }.except(nil)
      fields.transform_values { |field| Gone.new(field.since, Time.zone.at(field.since_at), newest.select { |from, _| from >= field.since }.values.flatten) }
    end

    # Whether a field that was gone from these topics is back with this event. Another topic can have it all the time, so a
    # topic that lacks it for long enough by itself still does. One that forgot the field never had it since.
    def back?(path, one, topics)
      one.fields.include?(path) && (topics.include?(one.topic) || topics.none? do |name|
        field = (topic(name) || @every).known[path]
        field.nil? || field.gone?(one.event.created_at.to_i)
      end)
    end

    # Nil for an event that names none, or one too many.
    def topic(name)
      @topics.fetch(name) { @topics[name] = (@source.shapes.find_by(topic: name) || new_topic(name) if name.present?) }
    end

    def new_topic(name)
      @source.shapes.build(topic: name) if @source.shapes.count + @topics.values.compact.count(&:new_record?) <= Shape::TOPICS
    end

    def usual?(path, topic)
      (topic(topic) || @every).usual?(path)
    end
end
