# A field that the message of a connection uses, and that some kinds of events stopped having. Each run of a message says which
# fields it looked for, and whether the event had them (Delivery#fields_found), so postie finds a lost one when a delivery ends.
# It goes once newer events of all these kinds have the field again, or with a save after which the message does without it. A
# person closes it.
class LostField < ApplicationRecord
  NEWEST = 1_000 # events of a kind that postie looks back at
  HAD = 30 # events that had it, and hardly one in a hundred that did not
  MISSED = 3 # events in a row that do not

  # A name can have a quote or a backslash, which no path of JSON in SQLite can say.
  FOUND = "(SELECT value FROM json_each(fields_found) WHERE key = ?)"

  belongs_to :connection
  delegate :project, to: :connection, allow_nil: true

  after_commit -> { OpenPages.refresh { project } }

  scope :open, -> { where(closed_at: nil) }

  class << self
    # The message is out by then, so a failure here is only one for the log.
    def learn_from(delivery)
      connection, found = delivery.connection, delivery.fields_found
      topic, came_at = Event.where(id: delivery.event_id).pick(:topic, :created_at)
      known = connection.lost_fields.select { it.topics.include?(topic) }
      back = known.select { found[it.path] && it.since < came_at }.map(&:path) # An older event can go out again.
      missed = found.keys.reject { found[it] } - known.map(&:path)
      gone = missed.any? ? gone_since(missed, topic, connection) : {}
      update_for(connection, topic, back:, gone:) if back.any? || gone.any?
    rescue => error
      logger.error "postie did not look for lost fields in delivery #{delivery.id}: #{error.class}"
    end

    # What became of the messages for the newest events that went without any of these fields, in one query for any number of
    # connections: { connection id => [ [ status, how many, id of the newest event ] ] }.
    def outcomes(fields)
      missed = fields.group_by(&:connection).flat_map do |connection, lost|
        lost.flat_map(&:topics).uniq.map do |topic|
          any = lost.select { it.topics.include?(topic) }.map { sanitize_sql([ "events.created_at >= ? AND NOT #{FOUND}", it.since, it.path ]) }
          newest_deliveries(connection, topic).joins(:event).where(any.join(" OR ")).select(:connection_id, :status, :event_id)
        end
      end
      return {} if missed.empty?

      Delivery.with(missed:).from("missed AS deliveries").group(:connection_id, :status).order(:status)
        .pluck(:connection_id, :status, Arel.sql("count(*)"), Arel.sql("max(event_id)")).group_by(&:shift)
    end

    private
      # The deliveries of a connection for the newest events of a kind.
      def newest_deliveries(connection, topic)
        connection.deliveries.where(event: Event.where(source_id: connection.source_id, topic:).newest_first.limit(NEWEST))
      end

      # Those of these fields that events of this kind no longer have, with when the first of these events came. An event that a
      # person sent again counts once.
      def gone_since(paths, topic, connection)
        found = paths.map { Arel.sql sanitize_sql([ FOUND, it ]) }
        looks = newest_deliveries(connection, topic).order(event_id: :desc, id: :desc).pluck(:event_id, *found).uniq(&:first)

        paths.each_with_index.filter_map { |path, n|
          event_id = first_without(looks.filter_map { |id, *had| [ id, had[n] == 1 ] unless had[n].nil? })
          [ path, Event.where(id: event_id).pick(:created_at) ] if event_id
        }.to_h
      end

      # The first of the events in a row that lack a field now, or nil when it is not lost. Takes each event with whether it had
      # the field, newest first. A sender that goes over to a new version sends old and new events for a while, so just before
      # that row, as many events again do not count.
      def first_without(looks)
        row = looks.take_while { |_, had| !had }
        before = looks.drop(2 * row.size)

        row.last.first if row.size >= MISSED && looks.count(&:last) >= HAD && before.count { |_, had| !had } * 100 <= before.size
      end

      # The lock is for another delivery at the same moment, and for a person who saves another message.
      def update_for(connection, topic, back:, gone:)
        connection.with_lock do
          connection.lost_fields.where(path: back).each { it.topics == [ topic ] ? it.destroy! : it.update!(topics: it.topics - [ topic ]) }

          gone.slice(*Transform.fields_in(connection.transform)).each do |path, since|
            field = connection.lost_fields.find_or_initialize_by(path:)
            field.update!(topics: field.topics | [ topic ], since: [ field.since, since ].compact.min)
          end
        end
      end
  end

  def close
    update!(closed_at: Time.current)
  end
end
