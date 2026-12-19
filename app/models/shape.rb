# What the events of a source have in common: how often they had each field. There is one for each topic that the sender
# names, and one with the topic "" for all of them together, so that a field which leaves every topic at once is missed
# after a few events of any. Events without a name go by what they look like, each look under a topic that no sender can
# name.
class Shape < ApplicationRecord
  EVERY = ""
  UNNAMED = " " # starts the topic of events without a name. A name from a sender has no space there.
  TOPICS = 200 # of one source, since the sender names them
  LOOKS = 20 # of one source, for events without a name
  FIELDS = 5_000
  FORGOTTEN_AFTER = 1_000 # events without a field. What the sender sends since then is how its events look now.

  # A field that the events no longer have, and the paths of the fields that came when it left, or later.
  Gone = Data.define(:field, :arrived)

  belongs_to :source

  scope :unnamed, -> { where("starts_with(topic, ?)", UNNAMED).order(:id) }

  before_save -> { self.fields = known.transform_values { it.to_h.values } }

  def self.judge
    Source.where(id: Connection.select(:source_id)).find_each do |source|
      Judge.new(source).judge
    rescue => error
      logger.error "postie did not judge the events of source #{source.id}: #{error.class}"
    end
  end

  def named?
    !topic.start_with?(UNNAMED)
  end

  # Adds an event. A shape of every topic asks the one of the topic, since most topics never had most fields.
  def learn(seen, event, topic: nil)
    known.each do |path, field|
      if seen.include?(path)
        known[path] = field.seen(event.id, empty: seen[path].blank?)
      elsif seen.lack?(path) && (topic.nil? || topic.usual?(path))
        known[path] = field.missed(event.id, event.created_at.to_i)
      end
    end
    seen.paths.each { known[it] ||= Field.first(event.id) if known.size < FIELDS }
    known.delete_if { |_, field| field.missing > FORGOTTEN_AFTER }
  end

  # The fields that the events no longer have, { path: Gone }. An item of a list is no field of its own.
  def gone
    stopped = known.select { |path, field| field.stopped? && !path.end_with?(".*") }
    arrived = stopped.values.map(&:since).uniq.index_with { |since| known.filter_map { |path, field| path if field.there? && field.from >= since } }

    stopped.filter_map { |path, field|
      came = arrived[field.since]
      [ path, Gone.new(field, came) ] if field.stopped_for_good? || came.any? { near?(path, it) }
    }.to_h
  end

  def looked(id)
    gone.each_key { known[it] = known[it].with(looked: id) }
  end

  def usual?(path)
    known.key?(path) && known[path].usual?
  end

  # How much the body of an event looks like the ones before, from 0 to 1: the fields that both have, as a part of those of
  # the one that has more. The headers look alike for all events of a sender.
  def likeness(seen)
    before = known.filter_map { |path, field| path if field.steady? && path.start_with?("body") && (seen.include?(path) || seen.lack?(path)) }

    before.count { seen.include?(it) }.fdiv([ before.size, seen.paths.count { it.start_with?("body") } ].max)
  end

  def known
    @known ||= fields.transform_values { Field.new(*it) }
  end

  private
    # Whether a new field came where this one was: next to it or to an object around it, or elsewhere by the same name.
    def near?(path, new)
      (object, name), (around, other) = [ path, new ].map { |one| one.rpartition(".").values_at(0, 2) }

      name == other || "#{object}.".start_with?("#{around}.")
    end
end
