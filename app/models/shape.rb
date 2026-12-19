# What the events of a source have in common: how often they had each field. There is one for each topic that the sender
# names, and one with the topic "" for all of them together, so that a field which leaves every topic at once is missed
# after a few events of any.
class Shape < ApplicationRecord
  EVERY = ""
  TOPICS = 200 # of one source, since the sender names them
  FIELDS = 5_000
  FORGOTTEN_AFTER = 1_000 # events without a field. What the sender sends since then is how its events look now.

  belongs_to :source

  before_save -> { self.fields = known.transform_values { it.to_h.values } }

  def self.judge
    Source.where(id: Connection.select(:source_id)).find_each do |source|
      Judge.new(source).judge
    rescue => error
      logger.error "postie did not judge the events of source #{source.id}: #{error.class}"
    end
  end

  # Adds an event, and returns the paths of the fields that it lacks and that are gone by now. A shape of every topic
  # asks the one of the topic, since most topics never had most fields.
  def learn(seen, event, topic: nil)
    at = event.created_at.to_i
    gone = []

    known.each do |path, field|
      if seen.include?(path)
        known[path] = field.seen
      elsif seen.lack?(path) && (topic.nil? || topic.usual?(path))
        known[path] = field = field.missed(event.id, at)
        gone << path if field.gone?(at)
      end
    end
    seen.paths.each { known[it] ||= Field.first(event.id) if known.size < FIELDS }
    known.delete_if { |_, field| field.missing > FORGOTTEN_AFTER }
    self.last_event_id = event.id

    gone
  end

  def usual?(path)
    known.key?(path) && known[path].usual?
  end

  def known
    @known ||= fields.transform_values { Field.new(*it) }
  end
end
