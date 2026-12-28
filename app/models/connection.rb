class Connection < ApplicationRecord
  include Deletable, History, MadeOnce, Recorded

  belongs_to :project, default: -> { source&.project }
  belongs_to :source
  belongs_to :destination
  has_many :deliveries
  has_many :causes
  has_many :lost_fields, -> { order(:id) }
  has_many :drafts

  scope :paused, -> { where.not(paused_at: nil) }
  scope :stopped, -> { paused.or(where.not(id: working)) }
  scope :by_name, -> {
    eager_load(:source, :destination).order("sources.name COLLATE NOCASE", "destinations.name COLLATE NOCASE", :id)
  }

  records_changes undoes: %i[ source_id destination_id paused_at deletes_at ]

  validate :transform_runs, if: :destination, unless: :paused_at_changed?
  validate :ends_stay
  validate :ends_share_project
  validate :still_works, on: :update

  before_update :finish_lost_fields

  # What waited for the destination before goes to this one, and so does what failed there, once a person sends it again.
  after_update_commit :change_lines, if: :saved_change_to_destination_id?
  after_update :let_go, if: :resumed?
  after_update_commit :line_up, if: :resumed?

  def name
    "#{source.name} to #{destination.name}"
  end

  def transform=(transform)
    super(Transform.parse(transform))
  end

  # The others that join the same two.
  def beside
    self.class.staying.where(source:, destination:).where.not(id:)
  end

  # One that sends the same message, also when it is paused.
  def twin
    beside.find { it.transform == transform }
  end

  # The same as long as nobody saves something else.
  def setup_digest
    Digest::SHA256.hexdigest(slice(:source_id, :destination_id, :transform).to_json)
  end

  def belongings
    [ deliveries ]
  end

  # A connection goes with either end.
  def self.staying
    super.where(source: Source.staying, destination: Destination.staying)
  end

  def self.working
    super.where(source: Source.working, destination: Destination.working)
  end

  # An end can go after the connection was read, and before the end is.
  def staying?
    super && source.present? && source.staying? && destination.present? && destination.staying?
  end

  def self.with_ends
    includes(:source, :destination).select(&:staying?)
  end

  def paused? = paused_at?

  # Why all its deliveries wait: it is :paused, or its destination is :throttled, :down or :catching_up. Or nil.
  def hold
    paused? ? :paused : (destination.health.to_sym unless destination.up?)
  end

  # How many of its deliveries wait.
  def backlog
    deliveries.pending.count
  end

  # Of the events that came before it, the newest that its flow does not leave out, or nil.
  def newest_to_send
    source.events.where.missing(:deliveries).fitting(1.megabyte).first(20)
      .find { !Transform.run_event(transform, it, destination.kind).is_a?(Transform::Skipped) }
  end

  # Why its backlog waits, the first that holds: all of it (see #hold), then deliveries that wait for a try of their own
  # (:retrying), then a turn (:in_line). Or nil when its deliveries go out as they come.
  def wait(backlog, retrying: 0)
    hold || (:retrying if retrying.positive?) || (:in_line if in_line?(backlog))
  end

  # Whether its backlog waits for its turn. One alone in a line is on its way.
  def in_line?(backlog)
    backlog > 1 && destination.next_turn_at?
  end

  # postie still takes every event, and its deliveries wait here. An old transform that no longer runs stops neither this nor
  # resume.
  def pause
    update_attribute(:paused_at, Time.current) unless paused?
  end

  # What waited goes out, oldest first.
  def resume
    update_attribute(:paused_at, nil) if paused?
  end

  # How many messages that wait go out when this is saved.
  def sent_by_save
    lets_go = paused_at_changed? || destination_id_changed?
    lets_go && hold.in?([ nil, :catching_up ]) ? backlog : 0
  end

  private
    # An end can have another name later, or be gone.
    def change_details
      details = super
      moves = details.slice("source_id", "destination_id")
      details["names"] = names_of_ends(moves) if moves.any?
      details
    end

    def names_of_ends(moves)
      ends = { "source_id" => Source, "destination_id" => Destination }
      moves.to_h { |column, ids| [ column, ids.map { |id| ends[column].find(id).name } ] }
    end

    # Another source has other events, and another message can do without a field. Until the save, the connection in the
    # database has the names that people know from the alert.
    def finish_lost_fields
      fields = LostField.where(connection: self)

      if will_save_change_to_source_id?
        LostField.finish fields
      elsif will_save_change_to_transform?
        LostField.finish fields.where.not(path: Transform.fields_in(transform))
      end
    end

    def resumed?
      saved_change_to_paused_at? && !paused?
    end

    # What waited has its 3 days from now.
    def let_go
      Delivery.make_due(deliveries, give_up_at: Delivery::GIVE_UP_AFTER.from_now)
    end

    # While the destination is down, what waited waits for that again, and so does the outage, which ended when nothing
    # waited.
    def line_up
      Cause.behind(:outage, destination, since: destination.failing_since) if destination.down?
      destination.line_up
    end

    def ends_stay
      { source:, destination: }.each do |name, thing|
        errors.add(name, "is deleted.") if thing && attribute_changed?("#{name}_id") && !thing.staying?
      end
    end

    def ends_share_project
      { source:, destination: }.each do |name, thing|
        errors.add(name, "is in another project.") if thing && thing.project_id != project_id
      end
    end

    def still_works
      errors.add(:base, "This connection is deleted.") unless self.class.working.lock.exists?(id)
    end

    # What waits now for a destination that is down has its outage, which ended when nothing waited there.
    def change_lines
      Cause.follow_connections(deliveries)
      Cause.settle
      Cause.behind(:outage, destination, since: destination.failing_since) if destination.down?
      destination.line_up if Delivery.make_due(deliveries).positive?
    end

    def transform_runs
      error = Transform.validate(transform, destination.kind)
      errors.add(:transform, "is invalid. #{error}") if error
    end
end
