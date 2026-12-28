# The words for the fields that the message of a connection misses. They tell only what postie saw: which events came without
# which field, and what became of their messages.
module LostFieldsHelper
  def missing_fields(lost)
    "#{lost.fields.one? ? "A field is" : "#{lost.fields.size} fields are"} missing from the events of #{lost.connection.source.name}"
  end

  # "For 3 hours, push and star · created events have come without sender.login." Fields that left other kinds of events, or at
  # another time, have a sentence of their own.
  def lost_in_words(lost)
    together = lost.fields.group_by { [ time_ago_in_words(it.since), it.topics.sort_by(&:to_s) ] }

    safe_join together.map { |(time, topics), fields| safe_join [ "For #{time}, #{kinds_of_events topics} have come without ", field_names(fields.map(&:path)), "." ] }, " "
  end

  # What became of the messages of a row, read once for all rows of the wire, as LostField.outcomes has it.
  def lost_outcomes(lost)
    @lost_outcomes ||= LostField.outcomes(needs.rows.grep(Wire::LostFields).flat_map(&:fields))
    @lost_outcomes.fetch(lost.connection.id, [])
  end

  # "12 messages went out without it, 2 messages failed, and postie skipped 3 events."
  def outcomes_in_words(outcomes, lost)
    words = outcomes.select { |status, *| status.in?(%w[ delivered failed skipped ]) }.map do |status, count, _|
      count = "#{number_with_delimiter count}#{"+" if outcomes.sum(&:second) >= LostField::NEWEST}"

      case status
      when "delivered" then "#{pluralize count, "message"} went out without #{lost.fields.one? ? "it" : "them"}"
      when "failed" then "#{pluralize count, "message"} failed"
      else "postie skipped #{pluralize count, "event"}"
      end
    end

    "#{words.to_sentence}." if words.any?
  end

  def field_names(paths)
    to_sentence paths.map { tag.code(short_path(it)) }
  end

  # As in "push, star, and other events".
  def kinds_of_events(topics)
    named = topics.compact
    return "events" if named.empty?

    others = named.size > 4 ? "#{topics.size - 3} other kinds of" : ("other" if named != topics)
    "#{[ *named.first(named.size > 4 ? 3 : 4), *others ].to_sentence} events"
  end
end
