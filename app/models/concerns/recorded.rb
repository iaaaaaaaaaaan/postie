# Writes every change of a record into the change log, in the transaction that makes it. A model says what the log knows
# of its columns:
#
#   records_changes undoes: %i[ name kind ], shows: %i[ signature_check ], skips: %i[ health ]
#
#   undoes  the values, and an Undo can put the old one back
#   shows   the values
#   skips   nothing, because postie keeps it for itself
#
# Of any other column the log says only that it changed. So a new one brings no secret into the log.
module Recorded
  extend ActiveSupport::Concern

  included do
    class_attribute :columns_undone, :columns_shown, :columns_skipped, default: []
    has_one :last_change, -> { newest_first }, class_name: "Change", as: :subject

    after_create -> { Change.record(self, "created") }
    after_update :record_change
  end

  class_methods do
    def records_changes(undoes: [], shows: [], skips: [])
      self.columns_undone = undoes.map(&:to_s)
      self.columns_shown = shows.map(&:to_s)
      self.columns_skipped = skips.map(&:to_s)
    end

    # What the change log calls it: "source", or "destination" for each kind of them.
    def change_type
      base_class.model_name.element
    end
  end

  def change_place
    "#{self.class.change_type}:#{id}"
  end

  def name_in_log
    name
  end

  # A person can be deactivated, and is never deleted.
  def staying?
    true
  end

  private
    def record_change
      details = change_details
      Change.record(self, "updated", details) if details.any?
    end

    def change_details
      changed = saved_changes.except("updated_at", *columns_skipped)
      changed.to_h { |column, values| [ column, (values if column.in?(columns_undone + columns_shown)) ] }
    end
end
