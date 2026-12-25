# The words for the fields that the events of a source no longer have. They tell only what postie saw: which events came
# without which field, and what became of the message for each of them.
module LostFieldsHelper
  # How a message does that a person changed, and that misses none of the fields any more. The first that is true counts.
  STANDINGS = { "failing" => "but it fails for some events", "silent" => "but it sends nothing for these events", "blank" => "but it goes out with a blank where it had none" }.freeze

  def missing_fields(lost, source)
    count = LostField.innermost(lost).map(&:path).uniq.size

    "#{count == 1 ? "A field is" : "#{count} fields are"} missing from the events of #{source.name}"
  end

  # "For 3 hours, push and star · created events have come without sender.login, and with actor.login instead." Fields that
  # left other events, or at another time, get a sentence of their own.
  def shape_change(lost)
    fields = LostField.innermost(lost).group_by(&:path).values.map { |some| { path: some.first.path, moved_to: some.filter_map(&:moved_to).first, topics: some.flat_map(&:topics).uniq.sort, since: some.map(&:since).min } }

    safe_join fields.group_by { [ it[:topics], time_ago_in_words(it[:since]) ] }.map { |(topics, time), some|
      moved = some.filter_map { it[:moved_to] }

      safe_join [ "For #{time}, #{kinds_of_events topics} have come without ", field_names(some.map { it[:path] }), *([ ", and with ", field_names(moved), " instead" ] if moved.any?), "." ]
    }, " "
  end

  # "This message reads sender.login, so 3 messages went out with a blank. 2 messages with a blank did not arrive."
  # The wire gives the outcomes of all the connections of a source, as LostField.outcomes has them.
  def shape_effect(lost, who:, outcomes: nil)
    missed = lost.select(&:missed?)
    return standing_of(lost, who) if missed.empty?

    many = LostField.innermost(missed).many?
    words, refused = effects_on(missed, many, outcomes || LostField.outcomes(missed))
    words = words.any? ? ", so #{words.to_sentence}" : (", and has not missed #{many ? "them" : "it"} yet" if refused.nil?)

    safe_join [ "#{who} reads ", field_names(LostField.innermost(missed).map(&:path)), words, ".", *refused, *(" Choose another field, or a text to use when it is empty." if moves_of(missed).nil?) ]
  end

  def field_names(paths)
    to_sentence paths.uniq.map { tag.code(short_path(it)) }
  end

  # What a fix changes, { old path: new path }, as reads.js takes it, or nil when postie offers none.
  def moves_of(lost)
    lost.filter_map { it.fix.presence }.first
  end

  # The names of the new places.
  def new_places(lost)
    LostField.innermost(lost).map { short_path(it.moved_to) }.uniq.to_sentence
  end

  def use_instead(lost) = "Use #{new_places lost} instead"

  # Where a person repairs a message on the wire, or nothing once it misses none of them.
  def repair_shape(connection, lost)
    if moves_of(lost) then ui_button use_instead(lost), href: edit_connection_path(connection, fix: 1)
    elsif !lost.all?(&:settled?) then ui_button "Open the message", href: edit_connection_path(connection)
    end
  end

  private
    def standing_of(lost, who)
      it_or_them = LostField.innermost(lost).many? ? "them" : "it"
      if lost.any?(&:unknown?)
        return "#{who} changed, and postie cannot tell whether it still misses #{it_or_them}: it took too long, or no recent event is without #{it_or_them}. " \
          "postie looks again when the next events come. Until then, Output in the editor shows what it sends."
      end

      _, words = STANDINGS.find { |standing, _| lost.any? { it.standing == standing } }

      words ? "#{who} no longer reads #{it_or_them}, #{words}." : "#{who} no longer misses #{it_or_them}."
    end

    def kinds_of_events(topics)
      named = topics.reject { it.start_with?(Shape::UNNAMED) }
      return "events" if named.empty?

      others = named.size > 4 ? "#{topics.size - 3} other kinds of" : ("other" if named != topics)
      "#{[ *named.first(named.size > 4 ? 3 : 4), *others ].to_sentence} events"
    end

    # What became of the events that lack a field, each counted once, and a sentence of its own for the messages that the
    # destination did not take: these can have failed for another reason than the blank.
    def effects_on(lost, many, (statuses, refusals))
      reads = lost.each_with_object(Hash.new { |all, id| all[id] = [] }) { |one, all| one.event_ids.each { all[it] |= one.read_as } }
      connection = lost.first.connection_id
      refused = refusals.fetch(connection, []).flatten
      ended = statuses.fetch(connection, []).select { |_, id| reads.key?(id) }.group_by(&:first).transform_values { |some| some.map { |_, id| [ id, reads[id] ] } }
      blank = ->(status) { ended.fetch(status, []).select { |_, how| how.include?("text") } }

      others = ended.fetch("delivered", []) - blank.("delivered")
      apart, without = others.partition { |_, how| how == [ "thread" ] }
      nowhere = ended.fetch("skipped", [])
      unsure = nowhere.any? { |_, how| how.include?("unsure") }
      not_taken, failed = blank.("failed").partition { |id, _| refused.include?(id) }
      blanks = many ? "blanks" : "a blank"

      words = [
        ("#{pluralize blank.("delivered").size, "message"} went out with #{blanks}" if blank.("delivered").any?),
        ("#{pluralize without.size, "message"} went out without #{many ? "them" : "it"}" if without.any?),
        ("#{pluralize apart.size, "message"} went out on #{apart.one? ? "its" : "their"} own, outside a thread" if apart.any?),
        ("#{"up to " if unsure}#{pluralize nowhere.size, "event"} went nowhere" if nowhere.any?),
        ("#{pluralize failed.size, "message"} failed" if failed.any?)
      ].compact

      [ words, (" #{pluralize not_taken.size, "message"} with #{blanks} did not arrive." if not_taken.any?) ]
    end
end
