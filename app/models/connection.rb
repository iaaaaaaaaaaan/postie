class Connection < ApplicationRecord
  belongs_to :source
  belongs_to :destination

  validate :transform_runs

  def name
    "#{source.name} to #{destination.name}"
  end

  # The editor sends the flow as JSON text.
  def transform=(flow)
    super(flow.is_a?(String) ? JSON.parse(flow) : flow)
  rescue JSON::ParserError
    super(flow)
  end

  private
    def transform_runs
      error = Transform.validate(transform)
      errors.add(:transform, "is invalid. #{error}") if error
    end
end
