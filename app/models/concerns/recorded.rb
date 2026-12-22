# Writes every change of a record into the change log, in the transaction that makes it. A model says what of it is setup:
#
#   records_changes names: %i[ name ], shows: %i[ kind ], types: %i[ region ], hides: %i[ token ], skips: %i[ health ]
#
#   names   the log keeps the text, so an undo can put it back. A person types it, but to show it to everybody.
#   shows   the log keeps the value: an entry of a list, a number, a time or another record, so there is no key in it
#   types   any other text that a person types. A key can be there by mistake, and the log lives longer than the page, so it
#           says only that the text changed.
#   hides   a secret. The log says only that it changed.
#   skips   no setup: postie keeps it for itself, or it follows from the rest
#   of      what it is a part of, as a handle is of a user. A change of the part is a change of that.
#
# A column that is in none of them is hidden, and a test asks where it belongs. Only what goes through a save is seen:
# test/test_helpers/setup_watch.rb fails a test in which a request or a job changes the setup in another way.
module Recorded
  extend ActiveSupport::Concern

  OWN_COLUMNS = %w[ id created_at updated_at ]

  included do
    class_attribute :columns_named, :columns_shown, :columns_typed, :columns_hidden, :columns_skipped, default: []
    class_attribute :part_of

    # This copy can be older than the row, when two people save at the same moment. The log says what was really there.
    # A row that went meanwhile cannot change any more, and goes only once.
    before_update -> { @setup_before = row(lock: Change::LOCK).setup_values }
    before_destroy -> { @setup_before, @goes_along = self.class.unscoped.lock(Change::LOCK).find_by(id:)&.setup_values, goes_along.to_a }

    after_create -> { record_change "created", {}, row.setup_values }
    after_update -> { record_change "updated", @setup_before, row.setup_values }
    after_destroy -> { record_change "deleted", @setup_before, {}, along: @goes_along }, if: -> { @setup_before }
  end

  class_methods do
    def records_changes(names: [], shows: [], types: [], hides: [], skips: [], of: nil)
      self.part_of = of
      self.columns_named, self.columns_shown, self.columns_typed, self.columns_hidden, self.columns_skipped =
        [ names, shows, types, hides, skips ].map { |columns| columns.map(&:to_s) }
    end

    # What the change log calls it: "source", or "destination" for each kind of them.
    def change_type = base_class.model_name.element
  end

  def change_subject
    part_of ? public_send(part_of) : self
  end

  def change_place = "#{self.class.change_type}:#{id}"

  # What the log calls it, in its lines and its filters.
  def name_in_log = name

  # Where the log lists a change of it: here, and at whatever else it touches.
  def change_places = [ change_place ]

  # The connections that go when it goes, and what it goes with.
  def goes_along = Connection.none
  def goes_with = [ self ]

  # All that the log knows of it as it is now, by name.
  def setup_values
    attributes.except(*OWN_COLUMNS, *columns_skipped)
  end

  # What the log says of a value: the value, or only a few words.
  def side_of(name, value)
    if value.nil?
      Change::Side::NOTHING
    elsif name.in?(columns_named) || name.in?(columns_shown)
      Change::Side.whole(value, words_for(name, value))
    elsif name.in?(columns_typed)
      Change::Side::TYPED
    else
      Change::Side::SECRET
    end
  end

  def label_for(name)
    I18n.t(name, scope: [ :changes, self.class.change_type, :labels ], default: self.class.human_attribute_name(name))
  end

  # Takes the values that an undo puts back, the way that a page does it. False, with errors, when a rule says no.
  def put_back(values)
    update(values)
  end

  # Why one of them cannot come back, in words, or nil.
  def why_not_back(name, side) = nil

  # Why this person may not set these values, in words, or nil. A page and an undo ask the same question here.
  def refusal_for(person, values) = nil

  private
    # Also when this runs in the scope of a query, such as of what is due.
    def row(lock: false) = self.class.unscoped.lock(lock).find(id)

    def announce_deletion(at:)
      record_change "deleted", setup_values, {}, along: goes_along.to_a, deletes_at: at
    end

    def record_change(action, before, after, **)
      changed = (before.keys | after.keys).reject { before[it] == after[it] }
      aspects = changed.map do |name|
        Change::Aspect.new(name: change_name(name), label: label_for(name), was: side_of(name, before[name]), is: side_of(name, after[name]))
      end

      if change_subject == self
        Change.record(self, action, aspects, **) unless action == "updated" && aspects.empty?
      elsif aspects.any?
        Change.record(change_subject, "updated", aspects)
      end
    end

    # Such as handle.slack, for a handle of a user.
    def change_name(name)
      change_subject == self ? name : "#{self.class.change_type}.#{name}"
    end

    def words_for(name, value) = value.to_s
end
