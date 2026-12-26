class Connection < ApplicationRecord
  include Deletable, History, MadeOnce, ReadsFields, Recorded

  # "More than 5 within a minute" goes as one message.
  BUNDLE_OVER = [ 3, 5, 10, 20 ]
  BUNDLE_WITHIN = { 60 => "a minute", 300 => "5 minutes", 900 => "15 minutes" }

  belongs_to :source
  belongs_to :destination
  has_many :deliveries
  has_many :causes

  scope :paused, -> { where.not(paused_at: nil) }

  # Code can have a key in it, so the log has no transform.
  records_changes shows: %i[ source_id destination_id paused_at bundle_over bundle_within ], hides: %i[ transform ]

  validate :transform_runs, if: :destination
  validate :ends_stay
  validates :bundle_over, inclusion: { in: BUNDLE_OVER }, allow_nil: true
  validates :bundle_within, inclusion: { in: BUNDLE_WITHIN.keys }

  # What waited for the destination before goes to this one, and so does what failed there, once a person sends it again.
  after_update_commit :change_lines, if: :saved_change_to_destination_id?
  after_destroy_commit -> { Cause.settle }
  after_commit -> { OpenPages.refresh(:wire) }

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

  # One that sends the same message, also when it is paused. One that is about to be deleted does not count, so a person
  # who deletes a connection can make it again at once.
  def twin
    beside.where(bundle_over:, bundle_within:).find { it.transform == transform }
  end

  def goes_with = [ self, source, destination ]

  # Both ends are read after the connection, and it goes with either one, also in between.
  def self.with_ends = includes(:source, :destination).select(&:ends?)
  def ends? = source.present? && destination.present?

  # A connection goes with either end.
  def self.staying = super.where(source: Source.staying, destination: Destination.staying)

  # Reads all ids, which is one query for a whole page of changes.
  def why_not_back(name, side)
    ends = { "source_id" => Source, "destination_id" => Destination }[name]

    "#{side.text} is deleted." if ends && ends.ids.exclude?(side.value)
  end

  # Also at the ends that it had before it moved.
  def change_places
    ends = [ attributes, @setup_before || {} ].flat_map { [ "source:#{it["source_id"]}", "destination:#{it["destination_id"]}" ] if it.any? }

    [ change_place, *ends.compact.uniq ]
  end

  def paused? = paused_at?

  # Why all its deliveries wait: it is :paused, or its destination is :throttled, :down or :catching_up. Or nil.
  def hold
    paused? ? :paused : (destination.health.to_sym unless destination.up?)
  end

  def backlog
    Backlog.all(deliveries)[id]
  end

  # Of the events that came before it, the newest that its flow does not leave out, or nil.
  def newest_to_send
    events = source.events.where.missing(:deliveries).fitting(1.megabyte).first(20)

    events.zip(Transform.run_events(transform, events, destination.kind)).find { |_, outcome| !outcome.is_a?(Transform::Skipped) }&.first
  end

  # Why its backlog waits, the first that holds: all of it (see #hold), then deliveries that wait for a try of their own
  # (:retrying), then the rest of a burst or a turn (:in_line). Or nil when its deliveries go out as they come.
  def wait(backlog, retrying: 0)
    hold || (:retrying if retrying.positive?) || (:in_line if in_line?(backlog))
  end

  # Whether its backlog waits for the rest of a burst, or for its turn. One alone in a line is on its way.
  def in_line?(backlog)
    backlog.burst_at.present? || (backlog.count > 1 && destination.next_turn_at?)
  end

  # postie still takes every event, and its deliveries wait here. Neither of these two may lock this row FOR UPDATE:
  # a webhook that arrives then would skip this connection. An old transform that no longer runs stops neither.
  def pause
    update_attribute(:paused_at, Time.current) unless paused?
  end

  # What waited goes out, oldest first, and has its 3 days from now. While the destination is down, it waits for that again,
  # and so does the outage, which ended when nothing waited.
  def resume
    return unless paused?

    transaction do
      update_attribute(:paused_at, nil)
      Delivery.make_due(deliveries, give_up_at: Delivery::GIVE_UP_AFTER.from_now)
    end
    Cause.behind(:outage, destination, since: destination.failing_since) if destination.down?
    destination.line_up
  end

  # The log knows that a connection is paused, and since when from its own line. The time of a burst says something only with
  # bursts on.
  def setup_values
    { **super, "paused_at" => paused? || nil, "bundle_within" => (bundle_within if bundle_over) }
  end

  def side_of(name, value)
    name == "paused_at" ? Change::Side.whole(value || nil, value ? "paused" : "on") : super
  end

  # To take back a pause resumes, so what waited goes out. Where the log had no time of a burst, the usual one comes back.
  def put_back(values)
    (values["paused_at"] ? pause : resume) if values.key?("paused_at")
    values = values.except("paused_at")
    values["bundle_within"] ||= self.class.column_defaults["bundle_within"] if values.key?("bundle_within")
    values.empty? || super(values)
  end

  def bundles?
    bundle_over? && Transform.bundles?(destination.kind)
  end

  # When the next message may go, if a burst is on: as many as a person wants to see one by one went out a short
  # time ago. What comes until then goes together. A destination with a slow pace needs its own time for that many.
  def next_bundle_at
    return unless bundles?

    within = [ bundle_within, destination.seconds_for(bundle_over) ].max.seconds
    deliveries.pending.where(bundle_at: Time.current..).minimum(:bundle_at) ||
      deliveries.where(delivered_at: within.ago..).order(delivered_at: :desc).offset(bundle_over - 1).pick(:delivered_at)&.+(within)
  end

  private
    def words_for(name, value)
      case name
      when "source_id" then Source.find_by(id: value)&.name || "a deleted source"
      when "destination_id" then Destination.find_by(id: value)&.name || "a deleted destination"
      when "bundle_over" then "more than #{value} events"
      when "bundle_within" then BUNDLE_WITHIN.fetch(value, "#{value} seconds")
      else super
      end
    end

    # The deletion named what goes with it, and a person waits for no more than that to go.
    def ends_stay
      { source_id: source, destination_id: destination }.each do |name, thing|
        errors.add(name, "is about to be deleted. Take that back first.") if thing && attribute_changed?(name.to_s) && thing.going?
      end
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
