# What postie keeps about one field, in the order of the events.
#
#   from        the id of the first event that had it
#   last        the id of the last event that had something in it, or of the first that had it
#   had         events that had it
#   gaps        times that it was missing, and came back
#   longest     events in the longest of these
#   missing     events in a row that lack it now
#   since       the id of the first of these
#   since_at    when it came, in seconds
#   missing_at  when the last of these came
#   looked      the id of the last event for which postie looked at the messages, once the field is gone
class Shape::Field < Data.define(:from, :last, :had, :gaps, :longest, :missing, :since, :since_at, :missing_at, :looked)
  RARELY = 100
  ENOUGH = 30

  def self.first(id) = new(id, id, 1, 0, 0, 0, nil, nil, nil, nil)

  def seen(id, empty: false)
    seen = with(last: empty ? last : id, had: had + 1)
    return seen if missing.zero?

    seen.with(gaps: gaps + 1, longest: [ longest, missing ].max, missing: 0, since: nil, since_at: nil, missing_at: nil, looked: nil)
  end

  def missed(id, at)
    with(missing: missing + 1, since: since || id, since_at: since_at || at, missing_at: at)
  end

  def there? = missing.zero?

  # Whether the events of a topic had it all along, but for once, or one time in a hundred. Other fields come and go.
  def usual?
    had >= 3 && steady?
  end

  def steady?
    (gaps - 1) * RARELY <= had
  end

  # Whether the sender can have stopped sending it: many events had it, hardly one was without it and then had it again,
  # and now more in a row lack it than twice as many as ever before, though not all from one action at the sender.
  def stopped?
    told? || had >= [ ENOUGH, gaps * RARELY ].max && missing >= 3 && missing > 2 * longest && missing_at - since_at >= 1.minute
  end

  # Whether it stopped for good, also when nothing came in its place. Some events do not need every field, such as the
  # author of a build at night, so that takes a day, and as many events as it takes to know a field.
  def stopped_for_good?
    told? || missing >= ENOUGH && missing_at - since_at >= 1.day
  end

  private
    def told? = !looked.nil?
end
