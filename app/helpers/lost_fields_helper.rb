module LostFieldsHelper
  # What became of the events that lack a field, by what the message does with it and how the delivery ended.
  BLANKS = {
    [ "text", "delivered" ] => ->(count, blanks) { "#{pluralize count, "message"} went out with #{blanks}" },
    [ "thread", "delivered" ] => ->(count, _) { "#{pluralize count, "message"} went out on #{count == 1 ? "its" : "their"} own, outside a thread" },
    [ "rule", "skipped" ] => ->(count, _) { "#{pluralize count, "event"} went nowhere" },
    [ "text", "failed" ] => ->(count, _) { "#{pluralize count, "message"} failed" }
  }.freeze

  # "Since 3 hours ago, push and star · created events came without sender.login, and with actor.login instead."
  def shape_change(lost)
    topics = lost.flat_map(&:topics).uniq.compact_blank
    named = (topics.size > 4 ? [ *topics.first(3), "#{topics.size - 3} other kinds of" ] : topics).to_sentence
    moved = lost.filter_map(&:moved_to)

    safe_join [
      "Since #{time_ago_in_words lost.map(&:since).min} ago, #{[ named.presence, "events" ].compact.join(" ")} come without ", field_names(lost.map(&:path)),
      ([ ", and with ", field_names(moved), " instead" ] if moved.any?), "."
    ].flatten.compact
  end

  # "Its message reads sender.login, so 3 messages went out with a blank."
  def shape_effect(lost, who:)
    reads = [ "#{who} reads ", field_names(lost.map(&:path)) ]
    words = words_for(lost)

    safe_join [ *reads, words.any? ? ", so #{words.to_sentence}." : ". Nothing went out blank yet." ]
  end

  def field_names(paths)
    to_sentence paths.uniq.map { tag.code(short_path(it)) }
  end

  # { old path: new path }, as reads.js takes it, or nil when postie does not know where all of them went.
  def moves_of(lost)
    lost.to_h { [ it.path, it.moved_to ] } if lost.any? && lost.all?(&:moved_to)
  end

  # "Use actor.login instead". A value that moved into a list is in its first item.
  def use_instead(lost)
    fields = lost.map { |one| one.path.include?("*") ? one.moved_to : one.moved_to.sub("*", "0") }

    "Use #{fields.uniq.map { short_path(it) }.to_sentence} instead"
  end

  private
    def words_for(lost)
      lost.group_by(&:read_as).flat_map do |read_as, some|
        ids = some.flat_map(&:event_ids).uniq
        ended = Delivery.where(connection_id: some.first.connection_id, event_id: ids).group(:status).count

        BLANKS.filter_map do |(read, status), words|
          instance_exec(ended[status], some.many? ? "blanks" : "a blank", &words) if read == read_as && ended.key?(status)
        end
      end
    end
end
