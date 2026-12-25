# postie works in UTC. Each time that a person reads gets its words here, and only the words are in the zone of the person,
# which the browser says in a cookie, see app/javascript/time_zone.js. While postie does not know it, they are in UTC and say so.
module TimesHelper
  FORMATS = {
    minute: "%H:%M",
    second: "%T",
    millisecond: "%T.%L",
    date_and_minute: "%d %b %H:%M",
    day_and_second: "%d %b %T",
    date_and_second: "%Y-%m-%d %T",
    day: "%b %-d",
    long_day: "%B %-d",
    full: "%A, %B %-d, %Y at %-I:%M:%S %p %Z" # as in the list of events of the editor
  }.freeze

  # A time in one of the formats, or in the words of the block, such as "4 min ago". The full time shows on hover.
  def shown_time(time, format = nil, **options)
    time_tag time, (format ? words_of_time(time, format) : yield), title: words_of_time(time, :full), **options
  end

  def words_of_time(time, format)
    local_time(time).strftime(FORMATS.fetch(format))
  end

  # A time without a label, with its date.
  def dated(time)
    shown_time(time) { "#{words_of_time(time, :date_and_second)}#{" UTC" if shows_utc?}" }
  end

  # A time in a sentence. It has no date when it is today.
  def clock(time)
    shown_time(time) { "#{words_of_time(time, today?(time) ? :minute : :date_and_minute)}#{" UTC" if shows_utc?}" }
  end

  # In a column of times, with the day in words while it is near.
  def day_and_minute(time, **)
    days = (local_time(Time.current).to_date - local_time(time).to_date).to_i
    day = { 0 => "Today", 1 => "Yesterday" }.fetch(days) { words_of_time(time, :day) }

    shown_time(time, **) { "#{day}, #{words_of_time(time, :minute)}" }
  end

  def until_time(time)
    shown_time(time) { "#{words_of_time(time, :minute)}#{" UTC" if shows_utc?} on #{words_of_time(time, :long_day)}" }
  end

  # The day that a time is on, from its first moment.
  def shown_day(time)
    shown_time local_time(time).beginning_of_day.utc, :day
  end

  def same_day?(time, other)
    local_time(time).to_date == local_time(other).to_date
  end

  def today?(time)
    same_day?(time, Time.current)
  end

  # The label of times that have no zone of their own.
  def time_label(label)
    shows_utc? ? "#{label} (UTC)" : label
  end

  # For times that are far from their label, or nil.
  def utc_note
    "Times are UTC." if shows_utc?
  end

  private
    def local_time(time)
      time.in_time_zone(zone_of_browser)
    end

    # A name that postie does not know counts as none.
    def zone_of_browser
      Time.find_zone(cookies[:time_zone]) || Time.zone
    end

    def shows_utc?
      zone_of_browser == Time.zone
    end
end
