# Takes a change back. That is a change like any other: it goes the way that a page goes, under the rules that hold now,
# and it has its own line in the log. It puts back all that the change did, or nothing.
class Change::Undo
  def initialize(change, by:)
    @change, @person = change, by
  end

  # Why this person cannot take it back now, in words, or nil.
  def obstacle(subject = change.subject)
    if change.undone_by then "It is undone already."
    elsif change.undoes_id then "Make the change again instead."
    elsif subject.nil? then change.deleted? ? no_undo("deleted") : "#{change.subject_name} is deleted."
    elsif change.created? then no_undo("created")
    elsif change.updated? then not_kept || not_possible(subject) || moved_on(subject) || subject.refusal_for(person, values)
    end
  end

  # Returns why it did not, in words, or nil. The locks let one change of the thing follow another, so a second press finds
  # this one undone.
  def run
    refusal = nil

    Change.transaction do
      subject = change.association(:subject).klass.lock(Change::LOCK).find_by(id: change.subject_id)
      change.lock!

      refusal = obstacle(subject) || Current.set(undoing: change) { put_back(subject) }
      raise ActiveRecord::Rollback if refusal
    end
    refusal
  rescue ActiveRecord::RecordNotUnique
    "Somebody else took the old value at this moment."
  end

  private
    attr_reader :change, :person

    def aspects = change.aspects
    def no_undo(name) = change.phrase(:no_undo, name)

    # A secret that came with the change goes with the rest, by the rules of the thing itself.
    def values
      aspects.reject { it.is.secret? }.to_h { [ it.name, it.was.value ] }
    end

    def not_kept
      lost = aspects.find { !it.was.whole? }

      aspects.filter_map { no_undo(it.name) }.first ||
        if lost&.was&.secret? then "postie never keeps a secret, so it cannot put the old one back (#{lost.label})."
        elsif lost then "postie did not keep the old one, because it is long or can have a key in it (#{lost.label})."
        elsif values.empty? then "postie does not take a secret away (#{aspects.first.label})."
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

      before = subject.setup_values
      return words_of(subject.errors) unless subject.put_back(values)

      now = subject.reload.setup_values
      other = (before.keys | now.keys).find { |name| before[name] != now[name] && aspects.none? { it.name == name } }

      if other then "It would also undo a later change (#{subject.label_for(other)})."
      elsif !all_at?(:was, subject, now) then "postie could not put all of it back."
      end
    rescue ActiveRecord::RecordInvalid => invalid
      words_of(invalid.record.errors)
    end

    # It is still there, and nothing of it is gone.
    def keep(subject)
      change.update!(deletes_at: nil)
      change.tell_the_wire
      Change.record(subject, "kept", [])
      nil
    end

    # An error of a handle is in the errors of its user, and only the handle knows which one it is.
    def words_of(errors)
      errors.map { (it.try(:inner_error) || it).full_message }.uniq.map { "#{it.delete_suffix(".")}." }.join(" ")
    end
end
