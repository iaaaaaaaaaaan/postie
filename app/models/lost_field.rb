# A field that the message of a connection reads, and that the events of its source stopped having. Shape::Judge finds
# it, and forgets it when the sender sends the field again. A person closes it.
#
#   version   the message that missed it first
#   read_as   the ways in which the message misses it, as reads.js has them
#   moved_to  where the field is now, as far as postie can tell
#   fix       what the editor offers to change, { path: new path } for all fields of the message, or nothing
#   standing  how the message does now. A person can save one that no longer reads the field, and that is not whole again.
class LostField < ApplicationRecord
  COUNTED = 1_000
  LATEST = 5

  belongs_to :connection
  belongs_to :version, class_name: "Connection::Version", optional: true
  belongs_to :last_had, class_name: "Event", optional: true

  enum :standing, %w[ missed silent failing blank unknown settled ].index_by(&:itself), default: :missed

  after_commit -> { OpenPages.refresh(:wire) }

  scope :open, -> { where(closed_at: nil) }

  # A message that misses a field misses the object around it as well, which tells a person nothing more.
  def self.innermost(lost)
    lost.reject { |outer| lost.any? { it.path.start_with?("#{outer.path}.") } }
  end

  # What a person has to know of the open fields of a message: those that it misses, or how it does without the others.
  def self.news(open)
    open.select(&:missed?).presence || open
  end

  # What became of the events that these counted, by connection: { connection id => [ [ status, event id ] ] }, and the
  # failed ones that a destination refused, { connection id => [ [ event id ] ] }. Two queries for any number of them.
  def self.outcomes(lost)
    deliveries = Delivery.where(connection_id: lost.map(&:connection_id).uniq, event_id: lost.flat_map(&:event_ids).uniq)

    [ deliveries.pluck(:connection_id, :status, :event_id), deliveries.failed.where.associated(:attempts).distinct.pluck(:connection_id, :event_id) ]
      .map { |rows| rows.group_by(&:first).transform_values { |some| some.map { it.drop(1) } } }
  end

  def close
    update!(closed_at: Time.current)
  end

  def half_fixed? = silent? || failing? || blank? || unknown?

  # Whether another event tells anything new.
  def counting?
    !missed? || closed_at.nil? && event_ids.size < COUNTED
  end

  # The events that show what the message misses.
  def latest = [ *event_ids.last(LATEST), last_event_id ].compact.uniq

  # Takes an event for which the message misses the field.
  def miss(one, read_as)
    stand :missed
    self.topics |= [ one.topic ]
    self.last_event_id = [ last_event_id, one.event.id ].compact.max
    self.read_as |= [ read_as ]
  end

  # An event from before the message was written got another message.
  def count(one, sent: true)
    self.event_ids |= [ one.event.id ] if sent
  end

  # When the message misses the field after it was whole again, also a person who closed it has to know. The messages that
  # went out before are over.
  def stand(standing)
    assign_attributes(closed_at: nil, event_ids: []) if settled? && standing != :settled
    self.standing = standing
  end
end
