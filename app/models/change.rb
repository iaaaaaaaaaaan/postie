# One change of the setup: who made it, to what, when, and what it was before. Recorded writes it, and Change::Undo takes
# it back. It has nothing of an event, and no secret. It keeps the names of the person and of the thing, because both can
# be gone by the time that somebody reads it.
#
# A deletion is announced: deletes_at says when it happens, and is empty once it did, or once a person took it back.
class Change < ApplicationRecord
  KEPT_FOR = 1.year
  KEPT = 50_000
  PAGE = 50
  LONGEST_NAME = 150
  POSTIE = "postie"

  belongs_to :subject, polymorphic: true, optional: true
  belongs_to :undoes, class_name: "Change", optional: true
  has_one :undone_by, class_name: "Change", foreign_key: :undoes_id

  serialize :aspects, coder: Aspect::List
  encrypts :aspects

  enum :action, %w[ created updated deleted kept ].index_by(&:itself)

  after_create_commit -> { DeletionJob.set(wait_until: deletes_at).perform_later(id) }, if: :deletes_at?
  # The wire counts only what stays.
  after_create_commit :tell_the_wire, if: :deletes_at?

  scope :newest_first, -> { order(id: :desc) }
  scope :by, ->(author) { author.match?(/\A\d+\z/) ? where(actor_id: author) : where(actor_id: nil, actor_name: author) }
  # One thing, as "source:1", or all of a kind, as "source".
  scope :at, ->(place) { place.include?(":") ? where("? IN (SELECT value FROM json_each(changes.places))", place) : where(subject_type: place.classify) }
  # One row for each of these places that a change is at.
  scope :at_each, ->(places) { from("changes, json_each(changes.places) AS place").where("place.value IN (?)", places) }
  scope :leaving, -> { where.not(deletes_at: nil) }
  scope :due, -> { where(deletes_at: ..Time.current) }
  # Deletions that happened or happen now, and that nobody took back in time.
  scope :gone, -> { deleted.where(deletes_at: [ nil, ..Time.current ]).where.missing(:undone_by) }

  class << self
    # All saves of one thing in one transaction are one change. A deletion that was announced has its line already.
    def record(subject, action, aspects, along: [], **)
      change = (leaving.find_by(subject:) if action == "deleted") || open_changes[subject] ||
        new(subject:, action:, aspects: [], places: [], undoes: (Current.undoing if Current.undoing&.about?(subject)), **signature, **)

      change.take_in(subject, action, aspects, along)
      open_changes[subject] = change
    end

    # What a page says at each of these things, by thing: that it is about to go, or else the last change there.
    def newest_of(things)
      going, last = deletions_of(things), last_at(things.map(&:change_place))

      things.index_with { |thing| going[thing] || last[thing.change_place] }
    end

    # The deletion that was announced and takes each of these things, by thing.
    def deletions_of(things)
      going = leaving.to_a

      things.index_with { |thing| going.find { it.takes?(thing) } }
    end

    # Everyone who made one of them, as [ name, value for `by` ]. A person is called by what they are now, then by every
    # other name that the log has of them, newest first: an address can be somebody else's by now, and a name can change.
    def authors
      names = group(:actor_id, :actor_name).maximum(:id).sort_by { -it.last }.map(&:first)
      now = User.where(id: names.map(&:first)).to_h { [ it.id, it.name ] }

      names.group_by { |id, name| id || name }.map do |by, of_them|
        latest, *earlier = [ now[by], *of_them.map(&:last) ].compact.uniq
        [ [ latest, ("earlier #{earlier.to_sentence}" if earlier.any?) ].compact.join(", "), by.to_s ]
      end.sort
    end

    # Queues the deletions that are due again, for the job of one can be lost.
    def finish_deletions
      due.find_each { |change| DeletionJob.perform_later(change.id) }
    end

    def expire
      where(created_at: ...KEPT_FOR.ago).delete_all
      newest_first.offset(KEPT).delete_all
    end

    private
      def last_at(places)
        newest = at_each(places).group("place.value").maximum("changes.id")
        changes = where(id: newest.values).includes(:undoes).index_by(&:id)

        newest.transform_values { changes.fetch(it) }
      end

      # The changes of this transaction, by what they are about.
      def open_changes
        transaction, changes = Current.open_changes
        return changes if transaction == current_transaction.uuid

        {}.tap { Current.open_changes = [ current_transaction.uuid, it ] }
      end

      def signature
        case Current.actor
        in User => person then { actor_id: person.id, actor_name: person.name }
        in String => program then { actor_name: program }
        end
      end
  end

  # Adds what one more save did.
  def take_in(subject, action, saved, along)
    if action == "deleted"
      self.action, self.deletes_at = action, (deletes_at if new_record?)
      self.aspects = saved + [ Aspect.of_connections(along) ].compact
    else
      self.aspects = in_order((aspects + saved).group_by(&:name).values.map { it.first.with(is: it.last.is) })
    end

    self.subject_name = subject.name.truncate(LONGEST_NAME)
    # An undo reaches every page that the change reached, so that none of them says the change last.
    self.places |= [ subject, *along ].flat_map(&:change_places) | Array(undoes&.places)
    save!
  end

  # Nobody can take it back any more, so all that there can be much of goes first, in batches. When postie stops in between,
  # the next run goes on.
  def finish_deletion
    return unless with_lock { over? }

    subject&.belongings&.each(&:delete_in_batches)

    transaction do
      thing = association(:subject).klass.lock.find_by(id: subject_id)
      lock!
      next unless over?

      thing ? thing.destroy! : update!(deletes_at: nil)
      tell_the_wire
    end
  end

  # Whether the time to take the deletion back is over.
  def over?
    deletes_at? && deletes_at.past?
  end

  # Once the deletion is announced, taken back or done for good.
  def tell_the_wire
    ActiveRecord.after_all_transactions_commit { OpenPages.refresh(:wire) }
  end

  # What it did, as in "mina@example.com renamed github", and as in "Renamed by mina@example.com". An undo says of what, and a
  # page can have another name for whoever did that.
  def did(by: undoes&.actor_name)
    if undoes then "undid “#{undoes.done} by #{by}” on"
    elsif undoes_id then "undid a change of"
    else words.fetch(:did)
    end
  end

  def done(by: undoes&.actor_name)
    if undoes then "“#{undoes.done} by #{by}” undone"
    elsif undoes_id then "A change undone"
    else words.fetch(:done)
    end
  end

  # Whether the words say which part of the thing changed, as "renamed" and "replaced the URL of" do.
  def mentions?(aspect)
    did.downcase.include?(aspect.label.downcase)
  end

  # Words about one thing: those for retired_credential.url, or else those for any retired credential.
  def phrase(scope, name)
    [ name, Aspect.group(name) ].uniq.filter_map { I18n.t(it, scope: [ :changes, type, scope ], default: nil) }.first
  end

  def about?(record)
    subject_type == record.class.polymorphic_name && subject_id == record.id
  end

  # Whether the thing goes with this deletion that was announced.
  def takes?(thing)
    deletes_at? && thing.goes_with.any? { about?(it) }
  end

  private
    # As the words list them, so that the first one is what a person did.
    def in_order(aspects)
      order = I18n.t("changes.#{type}.aspects").keys
      aspects.sort_by.with_index { |aspect, index| [ order.index(aspect.group.to_sym) || order.size, index ] }
    end

    # Those of the one thing that changed, or of the first one that leads. Or only that something did.
    def words
      return I18n.t(action, scope: [ :changes, type ]) unless updated?

      known = aspects.map { words_of(it) }
      one = known.uniq.one? ? known.first : known.compact.find { it[:leads] }

      one || I18n.t("changes.#{type}.updated")
    end

    # An older line can name a part that has no words any more, of a group that has words for its other parts only.
    def words_of(aspect)
      happened = if aspect.set? then :set elsif aspect.cleared? then :cleared else :changed end
      words = phrase(:aspects, aspect.name)
      said = words && (words[happened] || words[:changed])

      said && { leads: words[:leads], **said }
    end

    def type = subject_type.underscore
end
