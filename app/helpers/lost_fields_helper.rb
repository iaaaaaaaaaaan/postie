module LostFieldsHelper
  # What became of the events that lack a field, by what the message does with it and how the delivery ended. A message that
  # postie could make, and that the destination did not take, can have failed for a reason of its own.
  BLANKS = {
    [ "text", "delivered" ] => ->(count, many) { "#{pluralize count, "message"} went out with #{many ? "blanks" : "a blank"}" },
    [ "thread", "delivered" ] => ->(count, _) { "#{pluralize count, "message"} went out on #{count == 1 ? "its" : "their"} own, outside a thread" },
    [ "rule", "delivered" ] => ->(count, many) { "#{pluralize count, "message"} went out without #{many ? "them" : "it"}" },
    [ "rule", "skipped" ] => ->(count, _) { "#{pluralize count, "event"} went nowhere" },
    [ "text", "refused" ] => ->(count, many) { "#{pluralize count, "message"} with #{many ? "blanks" : "a blank"} did not arrive" },
    [ "text", "failed" ] => ->(count, _) { "#{pluralize count, "message"} failed" }
  }.freeze

  # "Since 3 hours ago, push and star · created events come without sender.login, and with actor.login instead." Fields that
  # left other events, or at another time, get a sentence of their own.
  def shape_change(lost)
    fields = lost.group_by(&:path).values.map { |some| { path: some.first.path, moved_to: some.filter_map(&:moved_to).first, topics: some.flat_map(&:topics).uniq.sort, since: some.map(&:since).min } }

    safe_join fields.group_by { [ it[:topics], time_ago_in_words(it[:since]) ] }.map { |(topics, ago), some|
      moved = some.filter_map { it[:moved_to] }

      safe_join [ "Since #{ago} ago, #{kinds_of_events topics} come without ", field_names(some.map { it[:path] }), *([ ", and with ", field_names(moved), " instead" ] if moved.any?), "." ]
    }, " "
  end

  # "Its message reads sender.login, so 3 messages went out with a blank. 2 messages with a blank did not arrive."
  def shape_effect(lost, who:)
    refused, words = words_for(lost).partition { |status, _| status == "refused" }.map { it.map(&:last) }
    rest = refused.presence || (words.empty? ? [ "Nothing went out blank yet" ] : [])

    safe_join [ "#{who} reads ", field_names(lost.map(&:path)), (", so #{words.to_sentence}" if words.any?), ".", *rest.map { " #{it}." } ]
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
    def kinds_of_events(topics)
      named = topics.reject { it.start_with?(Shape::UNNAMED) }
      return "events" if named.empty?

      others = named.size > 4 ? "#{topics.size - 3} other kinds of" : ("other" if named != topics)
      "#{[ *named.first(named.size > 4 ? 3 : 4), *others ].to_sentence} events"
    end

    def words_for(lost)
      lost.group_by(&:read_as).flat_map do |read_as, some|
        ids = some.flat_map(&:event_ids).uniq
        deliveries = Delivery.where(connection_id: some.first.connection_id, event_id: ids)
        refused = deliveries.failed.where.associated(:attempts).distinct.count
        ended = deliveries.group(:status).count.then { it.merge("refused" => refused, "failed" => it.fetch("failed", 0) - refused) }

        BLANKS.filter_map do |(read, status), words|
          [ status, instance_exec(ended[status], some.many?, &words) ] if read == read_as && ended[status]&.positive?
        end
      end
    end
end
