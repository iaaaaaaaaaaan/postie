# The fields that the message of a connection misses, until a person closes them.
class Wire::LostFields < Data.define(:connection, :fields)
  def self.all
    LostField.open.includes(connection: %i[ source destination ]).order(:id).group_by(&:connection).filter_map { |connection, fields| new(connection, fields) if connection&.ends? }
  end
end
