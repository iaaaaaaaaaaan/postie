# The recent events on which a person tries a draft, by kind: the newest three of each, and more for whoever asks. The
# recent ones of any kind are there too, so that a rule about an amount or a branch finds something.
class Draft::Examples
  FIRST = 3
  MORE = 10
  TOPICS = 200 # the ones with the newest events
  RECENT = 50 # events
  LARGEST = 2.megabytes # of one event
  TOGETHER = 4.megabytes # of all, since each change of the flow runs it on all of them

  # `kept` is the chosen event when it is older than those that show.
  Kind = Data.define(:topic, :events, :shown, :kept, :more) do
    def next_count
      shown.size + MORE
    end
  end

  # `counts` says of a topic how many events a person asked for. The list of a page ends with the same newest event for
  # as long as the page is open, so that nobody presses a row that came just then.
  def initialize(source, event_id: nil, newest_id: nil, counts: {})
    @source = source
    @event_id = event_id
    @newest_id = newest_id
    @counts = counts
  end

  # The kind with the newest event comes first.
  def kinds
    @kinds ||= events.group_by(&:topic).map { |topic, events| kind_from(topic, events) }
  end

  def events
    @events ||= all.where(id: ids).newest_first.to_a
  end

  # The kinds whose newest event is too large to be here.
  def too_large
    newest.reject { |_, id| ids.include?(id) }.keys
  end

  private
    def all
      Event.where(source: @source, id: ..@newest_id&.to_i)
    end

    # The id of the newest event of each topic.
    def newest
      @newest ||= all.group(:topic).order("MAX(id) DESC").limit(TOPICS).maximum(:id)
    end

    def kind_from(topic, events)
      row = events.first(count_of(topic))
      chosen = events.find { |event| event.id == @event_id }
      more = (events - row - [ chosen ]).any?
      Kind.new(topic:, events:, shown: row, kept: (chosen unless row.include?(chosen)), more:)
    end

    def count_of(topic)
      [ @counts[topic.to_s].to_i, FIRST ].max
    end

    # Of the candidates, those that fit together.
    def ids
      @ids ||= begin
        bytes = TOGETHER
        sizes = all.no_larger_than(LARGEST).where(id: candidates).pluck(:id, Arel.sql("octet_length(body)")).to_h
        (candidates & sizes.keys).select { |id| sizes[id] <= bytes && (bytes -= sizes[id]) }
      end
    end

    # The chosen event comes first, then the newest of each kind, and then those that show, with one more of each kind.
    # A query for each kind is the fast way, since one for all would sort every event of the source.
    def candidates
      @candidates ||= begin
        rows = newest.keys.flat_map { |topic| all.where(topic:).newest_first.limit(count_of(topic) + 1).ids }
        [ *@event_id, *newest.values, *rows.sort.reverse, *all.newest_first.limit(RECENT).ids ].uniq
      end
    end
end
