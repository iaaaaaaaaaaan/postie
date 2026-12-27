# The stream of events that one set of filters leaves, newest first.
class Wire
  PAGE = 50
  LONGEST = 200
  SEARCHED = 5_000
  COUNTED = 1_000
  # PostgreSQL refuses the pattern of a text that is several times as long.
  LONGEST_FIND = 1_000
  RANGES = { "hour" => 1.hour, "6_hours" => 6.hours, "day" => 1.day, "week" => 7.days }

  attr_reader :source, :find, :range, :cause, :limit, :before

  def self.sources
    counted = Event.where("events.source_id = sources.id").limit(COUNTED + 1).select("1")

    Source.order(:name).select("sources.*", "(SELECT count(*) FROM (#{counted.to_sql}) AS counted) AS events_count",
      "EXISTS (SELECT 1 FROM connections WHERE connections.source_id = sources.id) AS connected")
  end

  # The newest events of one source, as the wire has them.
  def self.newest_of(source, count)
    drawn source.events.newest_first.limit(count)
  end

  # What a line needs of its event.
  def self.drawn(events)
    events.described.includes(source: :connections, deliveries: [ :last_attempt, :resent_by, :destination, connection: :destination ]).select(&:source)
      .tap { |events| Source.find_lost_connections events.select { it.current_deliveries.empty? }.map(&:source) }
  end

  def initialize(source: nil, cause: nil, find: nil, range: nil, attention: nil, choose: nil, before: nil, limit: nil, newest: nil)
    @source = source
    @cause = cause
    @find = find.to_s.squish.first(LONGEST_FIND).presence
    @range = range if RANGES.key?(range)
    @attention = attention.present?
    @choosing = choose.present?
    @before = before.to_i if before.to_i.positive?
    @limit = limit.to_i.clamp(PAGE, LONGEST)
    @newest = newest.to_i if newest.to_i.positive?
  end

  def attention?
    @attention
  end

  # Whether a person picks events to send again.
  def choosing?
    @choosing
  end

  # All that the filters leave, and not only what one page shows.
  def events
    find ? search : matching
  end

  # Each line draws itself with the partial wire/lines/_<model>.
  def lines
    found.first(limit)
  end

  # The filters that show older events, or nil when there are none.
  def older
    if found.size > limit
      limit < LONGEST ? with(limit: limit + PAGE) : with(before: found[limit - 1].id, limit: nil)
    elsif last_searched
      with(before: last_searched, limit: nil)
    end
  end

  # The wire of an open page that someone reads still ends with the event that it ended with. It grows with each new one
  # up to LONGEST, and then leaves out the newest. What arrives after the count is for the next time, because it would
  # push out the last one.
  def down_to(last)
    ids = events.where(id: last..).order(:id).limit(LONGEST + 1).ids

    Wire.new(source:, cause:, find:, range:, attention: attention?, before: ids[LONGEST] || before, limit: [ ids.size, limit ].max, newest: ids.last)
  end

  def with(**changes)
    { source_id: source&.id, cause_id: cause&.id, find:, range:, attention: (1 if attention?), choose: (1 if choosing?), before:, limit: (limit if limit > PAGE), **changes }.compact
  end

  def payloads_too_large_to_search
    searched.where("octet_length(events.body) > ?", Event::Wired::DESCRIBED).count
  end

  # The oldest event that a search looks at, when there are older ones.
  def last_searched
    return unless find

    @last_searched ||= matching.newest_first.offset(SEARCHED - 1).limit(2).ids.then { |last, older| last if older }
  end

  private
    def found
      @found ||= Wire.drawn(events.newest_first.limit(limit + 1))
    end

    def matching
      events = source ? source.events : Event.all
      events = events.where(created_at: RANGES.fetch(range).ago..) if range
      events = events.where(id: ...before) if before
      events = events.where(id: ..@newest) if @newest
      events = events.where(id: cause.deliveries.select(:event_id)) if cause
      events = events.where(Delivery.in_trouble.where("deliveries.event_id = events.id").arel.exists) if attention?
      events
    end

    # No index finds a part of a word in JSON, so a search reads only the newest events and their smaller bodies.
    def search
      text = "%#{Event.sanitize_sql_like(find)}%"
      in_json = Wire::JsonPattern.new(find).to_s

      searched.where(<<~SQL, text:, in_json:, described: Event::Wired::DESCRIBED)
        events.source_id IN (SELECT id FROM sources WHERE name ILIKE :text)
          OR events.name ILIKE :text
          OR events.what ILIKE :text
          OR CASE WHEN octet_length(events.body) <= :described THEN events.body ~* :in_json END
      SQL
    end

    def searched
      matching.where(id: last_searched..)
    end
end
