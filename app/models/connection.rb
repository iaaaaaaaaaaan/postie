class Connection < ApplicationRecord
  include History, ReadsFields

  belongs_to :source
  belongs_to :destination

  validate :transform_runs, if: :destination

  def name
    "#{source.name} to #{destination.name}"
  end

  def starter
    Transform.starter(destination.kind)
  end

  def transform=(transform)
    super(Transform.parse(transform))
  end

  private
    def transform_runs
      error = Transform.validate(transform, destination.kind)
      errors.add(:transform, "is invalid. #{error}") if error
    end
end
