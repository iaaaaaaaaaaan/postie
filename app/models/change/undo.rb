# Takes a change back. That is a change like any other: it goes the way that a page goes, under the rules that hold now,
# and it has its own line in the log. It puts back all that the change did, or nothing.
class Change::Undo
  def initialize(change, by:)
    @change, @person = change, by
  end

  # Why this person cannot take it back now, in words, or nil.
  def obstacle(subject = change.subject)
    if change.undone_by
      "It is undone already."
    elsif change.undoes_id
      "Make the change again instead."
    elsif change.deleted?
      too_late(subject)
    elsif !subject&.staying?
      "#{change.subject_name} is deleted."
    elsif change.created?
      no_undo("created")
    elsif change.updated?
      not_kept || not_possible(subject) || moved_on(subject) || subject.refusal_for(person, values)
    end
  end

  # Returns why it did not, in words, or nil. The locks let one change of the thing follow another, so a second press finds
  # this one undone.
  def run
    refusal = nil

    Change.transaction do
      subject = change.association(:subject).klass.lock.find_by(id: change.subject_id)
      change.lock!

      refusal = obstacle(subject) || Current.set(undoing: change) { put_back(subject) }
      raise ActiveRecord::Rollback if refusal
    end
    refusal
  end

  private
    attr_reader :change, :person

    def aspects = change.aspects
    def no_undo(name) = change.phrase(:no_undo, name)

    def too_late(subject)
      "It is too late. #{change.subject_name} is deleted." if subject.nil? || subject.due?
    end

    # A secret that came with the change goes with the rest, by the rules of the thing itself.
    def values
      aspects.reject { it.is.secret? }.to_h { [ it.name, it.was.value ] }
    end

    def not_kept
      lost = aspects.find { !it.was.whole? }

      aspects.filter_map { no_undo(it.name) }.first ||
        if lost&.was&.secret? then "postie never keeps a secret, so it cannot put the old one back (#{lost.label})."
        elsif lost then "postie did not keep the old one, because it is long or can have a key in it (#{lost.label})."
        end
    end

    def not_possible(subject)
      aspects.filter_map { subject.why_not_back(it.name, it.was) }.first
    end

    # Then the undo would throw away what somebody did later. Where the log does not have the value, it knows of a change.
    def moved_on(subject)
      now = subject.setup_values
      unseen = aspects.reject { it.is.whole? }.map(&:name)

      "It changed again since." unless all_at?(:is, subject, now) && (unseen.empty? || later.none? { |change| change.aspects.any? { unseen.include?(it.name) } })
    end

    # Whether all that the change changed is now as it was before it, or as it is since. Words are only for what the log has
    # no value of, because finding them can take a query.
    def all_at?(side, subject, now)
      aspects.all? do |aspect|
        kept = aspect.public_send(side)
        kept.whole? ? kept.value == now[aspect.name] : kept == subject.side_of(aspect.name, now[aspect.name])
      end
    end

    def later
      Change.where(subject_type: change.subject_type, subject_id: change.subject_id, id: change.id.next..).find_each(batch_size: 50)
    end

    def put_back(subject)
      return keep(subject) if change.deleted?
      return words_of(subject.errors) unless subject.put_back(values)

      "postie could not put all of it back." unless all_at?(:was, subject, subject.reload.setup_values)
    rescue ActiveRecord::RecordInvalid => invalid
      words_of(invalid.record.errors)
    end

    # It is still there, and nothing of it is gone. No rule of today stops that.
    def keep(subject)
      subject.update_attribute :deletes_at, nil
      Change.record(subject, "kept", [])
      nil
    end

    def words_of(errors)
      errors.full_messages.map { "#{it.delete_suffix(".")}." }.join(" ")
    end
end
