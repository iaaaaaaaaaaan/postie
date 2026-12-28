# The fields that the message of a connection misses, until a person closes them.
class Wire::LostFields < Data.define(:connection, :fields)
  def self.all(project)
    ends = { connection: %i[ source destination ] }
    fields = project.lost_fields.open.includes(ends).order(:id).group_by(&:connection)

    fields.filter_map { |connection, lost| new(connection, lost) if connection&.staying? }
  end
end
