# The fields that the message of a connection reads, and that its source no longer sends.
module Connection::ReadsFields
  extend ActiveSupport::Concern

  included do
    has_many :lost_fields, -> { order(:id) }

    after_update -> { lost_fields.destroy_all }, if: :saved_change_to_source_id?
    after_update :check_lost_fields, if: -> { saved_change_to_transform? || saved_change_to_destination_id? }
  end

  # Looks at how the message does now for the events without these fields.
  def check_lost_fields
    Shape::Judge.new(source).review(self) if lost_fields.reset.any?
  end
end
