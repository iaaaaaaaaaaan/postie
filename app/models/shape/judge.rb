# Learns the shape of each new event of a source once, in their order, and then looks at the messages that read a field
# which the sender stopped sending. It runs in a job of its own, after the fact, and neither locks nor writes a delivery or
# an event.
class Shape::Judge
  EVENTS = 500 # at a time. Of a source that has more, postie looks at the newest.
  SLICE = 20
  SAMPLES = 50 # of the newest events, and of those from before a field was gone
  TIMES = 3 # at which fields went, to take samples from before
  LARGEST = 512.kilobytes
  SETTLED = 5.seconds # An event gets its id before it is stored, so others can still come before one that is younger.

  def initialize(source)
    @source = source
    @last_values, @moves = {}, {}
  end

  def judge
    @source.shapes.find_or_create_by!(topic: Shape::EVERY)

    Shape.transaction do
      @every = @source.shapes.lock("FOR UPDATE SKIP LOCKED").find_by(topic: Shape::EVERY)
      next unless @every && newest = newest_event

      names = learn(@every.last_event_id + 1..newest)
      @every.last_event_id = newest # also when postie learns from none of them, so that it looks at each once
      @losses = @source.connections.includes(:destination, :lost_fields).order(:id).map { Shape::Losses.new(it, self) }
      @losses.each(&:forget)
      look_at_messages(names)
      topics.save!(looked: newest)
      @losses.each(&:review)
      @losses.each(&:save) # after the last review, since a person who saves one of the messages waits for it
    end
  end

  # Looks at the message of one connection again, since a person just saved it.
  def review(connection)
    @every = @source.shapes.find_by(topic: Shape::EVERY) or return
    @losses = [ Shape::Losses.new(connection, self) ]
    @losses.each(&:review!)
  end

  delegate :gone, :back?, to: :topics

  # The fields that this event lacks, { path: Shape::Gone }.
  def lost_by(one)
    gone(one.topic).select { |path, _| one.fields.lack?(path) }
  end

  # Where the fields went that are gone from a topic, { path: new path }. When they left every topic at once, all events
  # tell, and else only those of the topic.
  def moves(topic)
    @moves[topic] ||= { **moves_of(topics.gone_from_every, samples), **moves_of(topics.gone_from(topic), samples.select { it.topic == topic }) }.slice(*gone(topic).keys)
  end

  # Some events to compare messages by, and the places of a field: the newest, and the newest from before a field was gone
  # that a message can read.
  def samples
    @samples ||= begin
      names = topics.names | @losses.flat_map(&:topics)
      left = names.flat_map { gone(it).to_a }.select { |path, _| @losses.any? { it.read?(path) } }.map { it.last.field }.uniq
      before = left.map(&:since).uniq.max(TIMES).flat_map { newest_of(...it, SAMPLES) }

      placed newest_of(..@every.last_event_id, SAMPLES) | before | left.map(&:last).uniq.max(SAMPLES)
    end
  end

  # These events with their topics, in their order.
  def placed(ids)
    ids.sort.each_slice(SLICE).flat_map { |some| seen(some).map { topics.place(it) } }
  end

  # What was in these fields when an event last had something there, by the id of that event for each path.
  def last_values(last)
    (last.to_a - @last_values.keys).group_by(&:last).each_slice(SLICE) do |slice|
      paths = slice.to_h
      seen(paths.keys).each { |one| paths[one.event.id].each { |path, id| @last_values[[ path, id ]] = one.fields[path] } }
    end

    last.to_h { |path, id| [ path, @last_values[[ path, id ]] ] }
  end

  private
    def topics = @topics ||= Shape::Topics.new(@source, @every)

    # Without the samples that a person sends from postie, which have only some of the fields, the repeats of a webhook, which
    # say nothing new, and the requests that were let in after they were refused, which can be older than they seem.
    def events
      @source.events.where(refused_at: nil, repeat_of_id: nil).where("octet_length(body) <= ?", LARGEST).where("headers->>'user-agent' IS DISTINCT FROM 'postie'")
    end

    def newest_event
      @source.events.where(id: @every.last_event_id + 1.., created_at: ..SETTLED.ago).maximum(:id)
    end

    # The ids of the newest of these events, in their order.
    def newest_of(range, limit = EVENTS)
      events.where(id: range).newest_first.limit(limit).ids.reverse
    end

    def seen(ids)
      @source.events.where(id: ids).order(:id).filter_map do |event|
        Thread.pass # to a delivery in another thread of this process
        Shape::Seen.of(event)
      end
    end

    # Returns the topics of these events.
    def learn(range)
      newest_of(range).each_slice(SLICE).flat_map { |ids| seen(ids).map { |one| topics.place(one).tap { topics.learn(it) }.topic } }.uniq
    end

    # Each message gets the events that lack a field which it can read and that postie did not look at yet. When a field
    # turns out to be gone, these are all since then.
    def look_at_messages(names)
      unseen = names.flat_map { gone(it).to_a }.filter_map { |path, left| first_unseen(left) if @losses.any? { it.read?(path) } }.min or return

      newest_of(unseen..@every.last_event_id).each_slice(SLICE) do |ids|
        lacking = placed(ids).map { |one| [ one, lost_by(one).select { |_, left| one.event.id >= first_unseen(left) } ] }
        @losses.each { it.add(lacking) }
      end
    end

    def first_unseen(left)
      left.field.looked ? left.field.looked + 1 : left.field.since
    end

    def moves_of(gone, events)
      gone.any? ? Shape::Move.all(gone, events.map(&:fields)) : {}
    end
end
