# An Undo puts the old values back and saves. So the rules of today hold for it, what follows from a change follows, and
# it is a change of its own in the log.
module Change::Undoable
  def undo
    errors.clear

    transaction do
      before = subject_before

      if before.nil?
        errors.add(:base, too_late)
      elsif !before.save(validate: !deletion?)
        tell_why_not(before)
      end
    end
    errors.none?
  end

  def undoable?
    before = subject_before
    before.present? && (deletion? || before.valid?)
  end

  # How many messages that wait an Undo lets go.
  def sent_by_undo
    before = subject_before
    before.is_a?(Connection) ? before.sent_by_save : 0
  end

  def deletion?
    columns["deletes_at"]&.last.present?
  end

  private
    # The thing with its old values, not saved. Nil when the log does not have them all, or it changed again since.
    def subject_before
      now = subject_type.constantize.find_by(id: subject_id)

      if now && goes_back?(now) && as_it_left?(now)
        now.tap { |thing| thing.assign_attributes(columns.transform_values(&:first)) }
      end
    end

    # What was restored does not go back: it would be gone at once.
    def goes_back?(now)
      if columns.key?("deletes_at")
        deletion? && !now.due?
      else
        now.staying? && columns.any? && columns.keys.all? { |column| column.in?(now.class.columns_undone) }
      end
    end

    def as_it_left?(now)
      columns.all? { |column, (_, is)| now[column].as_json == is }
    end

    # A place that is gone is told by the name that it had.
    def tell_why_not(before)
      places = details.fetch("names", {}).select { |column, _| before.errors.include?(column.delete_suffix("_id")) }

      if places.any?
        places.each_value { |was, _| errors.add(:base, "#{was} is deleted.") }
      else
        errors.merge!(before.errors)
      end
    end

    def too_late
      if subject&.staying?
        "It changed again since."
      elsif deletion?
        "It is too late. #{subject_name} is deleted."
      else
        "#{subject_name} is deleted."
      end
    end
end
