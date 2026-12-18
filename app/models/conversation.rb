# The messages of a connection that belong together, such as those of one pull request. The first one that the other
# side takes leaves its root, and the next ones join the thread under it.
class Conversation < ApplicationRecord
  belongs_to :connection

  # Yields the conversation that a message with this value joins, or nil when the connection keeps none, and takes the
  # outcome of sending it. create_or_find_by! holds the row until the transaction of the delivery ends, so two messages
  # that would both be the first go one after the other, and there is one thread.
  def self.join(connection, value)
    return yield(nil) if value.blank? || !connection.destination.class.threads?

    key = key_of(connection, value)
    conversation = where.not(root: nil).find_by(connection:, key:) || create_or_find_by!(connection:, key:)

    yield(conversation).tap { |outcome| conversation.start(outcome.root) if outcome.is_a?(Destination::Delivered) }
  end

  # A change of the place or of the value that decides starts new conversations, since an old root is of no use there.
  def self.key_of(connection, value)
    destination = connection.destination
    place = destination.fields.reject(&:secret).map { destination.public_send(it.name) }

    Digest::SHA256.hexdigest([ connection.id, destination.id, *place, connection.transform["thread"], value ].to_json)
  end
  private_class_method :key_of

  def start(root)
    update!(root:) if self.root.nil? && root
  end
end
