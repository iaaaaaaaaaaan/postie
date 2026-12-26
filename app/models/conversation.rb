# The events that belong to one issue of a tracker, such as those of one order. It is of the destination: every connection
# of a source and every test finds the same one. Its root says which issue it is, in which place.
class Conversation < ApplicationRecord
  belongs_to :destination

  # Yields the conversation that a message with this value joins, or nil when the destination keeps none, and gives what
  # the block does. create_or_find_by! holds the row until the transaction of the delivery ends, so two messages that
  # would both open the issue go one after the other, and there is one.
  def self.join(connection, value)
    yield (claim(identity_of(connection, value)) if value.present? && connection.destination.class.tracker?)
  end

  # The one that join would yield now, which stays unsaved when there is none yet.
  def self.peek(connection, value)
    find_or_initialize_by(identity_of(connection, value)) if value.present? && connection.destination.class.tracker?
  end

  # Needs the row of its destination too. Someone who is deleting that has it, and waits for this delivery. So this one
  # does not wait for them.
  def self.claim(identity)
    destination = identity[:destination]
    raise Destination::Unsendable, "Someone is deleting #{destination.name}." unless Destination.lock("FOR KEY SHARE SKIP LOCKED").exists?(destination.id)

    create_or_find_by!(identity)
  end
  private_class_method :claim

  def self.identity_of(connection, value)
    destination = connection.destination

    { destination:, key: Digest::SHA256.hexdigest([ "issue", connection.source_id, destination.id, value ].to_json) }
  end
  private_class_method :identity_of
end
