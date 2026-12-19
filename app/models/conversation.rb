# The messages of a connection that belong together, such as those of one pull request. The first one that the other
# side takes leaves its root, and the next ones join the thread under it. In a tracker it is one issue, which belongs to
# the destination: every connection of a source and every test finds the same one. Its root also says in which place.
class Conversation < ApplicationRecord
  belongs_to :connection, optional: true
  belongs_to :destination, optional: true

  # Yields the conversation that a message with this value joins, or nil when the connection keeps none, and takes the
  # outcome of sending it. create_or_find_by! holds the row until the transaction of the delivery ends, so two messages
  # that would both be the first go one after the other, and there is one thread. All that goes to one issue takes turns.
  def self.join(connection, value)
    return yield(nil) if value.blank? || !connection.destination.class.threads?

    identity = identity_of(connection, value)
    started = where.not(root: nil).find_by(identity) unless connection.destination.class.tracker?
    conversation = started || create_or_find_by!(identity)

    yield(conversation).tap { |outcome| conversation.start(outcome.root) if outcome.is_a?(Destination::Delivered) }
  end

  # The one that join would yield now, which stays unsaved when there is none yet.
  def self.peek(connection, value)
    find_or_initialize_by(identity_of(connection, value)) if value.present? && connection.destination.class.threads?
  end

  def self.identity_of(connection, value)
    destination = connection.destination

    { **(destination.class.tracker? ? { destination: } : { connection: }), key: key_of(connection, value) }
  end
  private_class_method :identity_of

  # A change of the place or of the value that decides starts new conversations, since an old root is of no use there.
  def self.key_of(connection, value)
    destination = connection.destination
    place = destination.fields.reject(&:secret).map { destination.public_send(it.name) }
    parts = destination.class.tracker? ? [ "issue", connection.source_id, destination.id ] : [ connection.id, destination.id, *place, connection.transform["thread"] ]

    Digest::SHA256.hexdigest([ *parts, value ].to_json)
  end
  private_class_method :key_of

  def start(root)
    update!(root:) if self.root.nil? && root
  end
end
