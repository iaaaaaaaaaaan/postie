# The fields that the message of a connection reads, and that its source no longer sends.
module Connection::ReadsFields
  extend ActiveSupport::Concern

  included do
    has_many :lost_fields, -> { order(:id) }

    after_update -> { lost_fields.destroy_all }, if: :saved_change_to_source_id?
    after_update :check_lost_fields, if: -> { saved_change_to_transform? || saved_change_to_destination_id? }
  end

  # Settles the lost fields that the message no longer misses in the last event without them.
  def check_lost_fields
    lost_fields.open.group_by(&:last_event_id).each do |id, lost|
      event = source.events.find_by(id:) or next
      missed = missed_fields(event, lost)
      lost.each { it.update!(settled_at: missed.include?(it.path) ? nil : it.settled_at || Time.current) }
    end
  end

  private
    def missed_fields(event, lost)
      values = Shape::Judge.new(source).last_values(lost.map(&:path), before: lost.map(&:first_event_id).min)

      Transform.missed(transform, [ [ event.envelope, values ] ], destination.kind).sole.keys
    end
end
