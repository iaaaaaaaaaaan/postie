# What postie keeps about one field, in the order of the events.
#
#   from       the id of the first event that had it
#   last       the id of the last event that had something in it, or of the first that had it
#   had        events that had it
#   gaps       times that it was missing, and came back
#   longest    events in the longest of these
#   missing    events in a row that lack it now
#   since      the id of the first of these
#   since_at   when it came, in seconds
class Shape::Field < Data.define(:from, :last, :had, :gaps, :longest, :missing, :since, :since_at)
  RARELY = 100
  MISSES = 3
  SURE = 90 # 3 without it after 30 that had it, or 9 after 10
  APART = 60 # seconds. One action at the sender can make several events at once.

  def self.first(id) = new(id, id, 1, 0, 0, 0, nil, nil)

  def seen(id, empty: false)
    seen = with(last: empty ? last : id, had: had + 1)
    return seen if missing.zero?

    seen.with(gaps: gaps + 1, longest: [ longest, missing ].max, missing: 0, since: nil, since_at: nil)
  end

  def missed(id, at)
    with(missing: missing + 1, since: since || id, since_at: since_at || at)
  end

  # Whether the events had it all along, but for once, or one time in a hundred. Other fields come and go.
  def usual?
    had >= MISSES && steady?
  end

  def steady?
    (gaps - 1) * RARELY <= had
  end

  # Whether the sender stopped sending it, by the last event that lacked it: several in a row did, over a minute or more,
  # more than twice as many as ever before, and too many for chance.
  def gone?(at)
    missing >= MISSES && usual? && had * missing >= SURE && missing > 2 * longest && at - since_at >= APART
  end
end
