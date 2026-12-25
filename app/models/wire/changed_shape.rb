# A source that stopped sending fields which the messages of its connections read, until a person closes it.
class Wire::ChangedShape < Data.define(:source, :lost)
  def self.all
    LostField.open.includes(connection: %i[ source destination ]).order(:id).select { it.connection&.ends? }.group_by { it.connection.source }.map { |source, lost| new(source, lost) }
  end

  # What there is to tell of the message of each connection.
  def connections
    lost.group_by(&:connection).transform_values { LostField.news(it) }
  end

  # Where a person has something to do.
  def unsettled
    connections.values.flat_map { |some| LostField.innermost(some.reject(&:settled?)) }
  end

  # The fields that those miss, each once however many messages read it.
  def gone = unsettled.uniq(&:path)
end
