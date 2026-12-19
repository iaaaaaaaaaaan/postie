# A field that the message of a connection reads, and that the events of its source stopped having. Shape::Judge finds
# it, and forgets it when the sender sends the field again. A save of a message that no longer misses it settles it,
# and a person closes it.
class LostField < ApplicationRecord
  COUNTED = 1_000

  belongs_to :connection

  enum :read_as, %w[ text rule thread ].index_by(&:itself), prefix: true

  scope :open, -> { where(closed_at: nil) }

  def close
    update!(closed_at: Time.current)
  end

  def settled? = settled_at?

  def settle
    update!(settled_at: Time.current) unless settled?
  end

  # When the message misses it after a save had settled it, also a person who closed it has to know. The messages that went
  # out before that save are over.
  def unsettle
    assign_attributes(settled_at: nil, closed_at: nil, event_ids: []) if settled?
  end

  # Whether another event tells anything new.
  def counting?
    settled? || closed_at.nil? && event_ids.size < COUNTED
  end

  # Takes an event whose message misses the field. `sent` is false for one that came before the message was written, when
  # another message went out.
  def add(one, read_as, sent: true)
    unsettle
    self.topics |= [ one.topic ]
    self.first_event_id = [ first_event_id, one.event.id ].compact.min
    self.last_event_id = [ last_event_id, one.event.id ].compact.max
    self.event_ids |= [ one.event.id ] if sent
    self.read_as = read_as if self.read_as.nil? || read_as == "text"
  end
end
