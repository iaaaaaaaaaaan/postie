# The events on which a person tries a flow in the editor of a connection: the most recent ones, whatever their topic, so
# that a rule about an amount or a branch finds something, and the newest of each topic that is not among them. The person
# can ask for older ones.
module Source::Examples
  TOPICS = 200 # the ones with the newest events
  RECENT = 50 # events
  LARGEST = 2.megabytes # of one event
  TOGETHER = 10.megabytes # of all that the editor gets at once

  # Events of one topic, or of none, newest first. The next older ones come before the id in `older`, which is nil when
  # there are none. `missed` says that the newest event is too large to be here.
  Group = Data.define(:topic, :events, :older, :missed)

  # The group whose newest event is the newest comes first. The event with the id `also` is there too, however old it is.
  def examples(also: nil)
    topics = events.group(:topic).order("MAX(id) DESC").limit(TOPICS).pluck(:topic, "MAX(id)", "MIN(id)")
    newest, recent = newest_of(topics), small_events.newest_first.limit(RECENT).ids
    here = within_limits(events.where(id: affordable(also.to_i, newest, recent))).group_by(&:topic)

    topics.map do |topic, first, oldest|
      some = here.fetch(topic, [])
      last = some.map(&:id).intersection(newest | recent).last

      Group.new(topic:, events: some, older: (last if last && last > oldest), missed: some.none? { it.id == first })
    end
  end

  # So many events of the same topic as this one that are older.
  def examples_before(event, count)
    here = within_limits(events.where(topic: event.topic, id: ...event.id)).first(count + 1)
    older = here[count - 1].id if here.size > count

    Group.new(topic: event.topic, events: here.first(count), older:, missed: false)
  end

  # The key of the Kind that the newest event looks like, whatever kind the source has, or nil without events.
  def recent_kind
    newest = within_limits(events).first
    Source::Kind.of(Webhook.new(headers: newest.headers, body: newest.body)).key if newest
  end

  private
    def small_events = events.where("octet_length(body) <= ?", LARGEST)
    def within_limits(events) = events.fitting(TOGETHER, each: LARGEST)

    # The ids of the newest small event of each of these topics.
    def newest_of(topics)
      newest = small_events.where(id: topics.map(&:second)).ids

      newest + topics.reject { newest.include?(it.second) }.filter_map { |topic, *| small_events.where(topic:).maximum(:id) }
    end

    # Those of these ids whose events fit together: first the one that a person came for, then the newest of each topic, the
    # smallest first, so that most topics have one, and then the recent ones, so that none is left out between two others.
    def affordable(also, newest, recent)
      bytes = TOGETHER

      small_events.where(id: [ also, *newest, *recent ]).pluck(:id, "octet_length(body)")
        .sort_by { |id, size| id == also ? [ 0 ] : newest.include?(id) ? [ 1, size ] : [ 2, -id ] }
        .take_while { |_, size| (bytes -= size) >= 0 }.map(&:first)
    end
end
