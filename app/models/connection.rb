class Connection < ApplicationRecord
  # "More than 5 within a minute" goes as one message.
  BUNDLE_OVER = [ 3, 5, 10, 20 ]
  BUNDLE_WITHIN = { 60 => "a minute", 300 => "5 minutes", 900 => "15 minutes" }

  belongs_to :source
  belongs_to :destination
  has_many :deliveries

  scope :paused, -> { where.not(paused_at: nil) }

  validate :transform_runs, if: :destination
  validates :bundle_over, inclusion: { in: BUNDLE_OVER }, allow_nil: true
  validates :bundle_within, inclusion: { in: BUNDLE_WITHIN.keys }

  # What waited for the destination before goes to this one.
  after_update_commit :change_lines, if: :saved_change_to_destination_id?
  after_update_commit -> { OpenPages.refresh(:wire) }, if: :saved_change_to_paused_at?

  def name
    "#{source.name} to #{destination.name}"
  end

  def starter
    Transform.starter(destination.kind)
  end

  def transform=(transform)
    super(Transform.parse(transform))
  end

  def paused? = paused_at?

  # Why all its deliveries wait: it is :paused, or its destination is :throttled, :down or :catching_up. Or nil.
  def hold
    paused? ? :paused : (destination.health.to_sym unless destination.up?)
  end

  # Whether that many pending deliveries wait for their turn or for the rest of their burst. One without a burst is on
  # its way.
  def in_line?(held)
    held.positive? && ((held > 1 && destination.next_turn_at?) || bundle_due_at.present?)
  end

  # When the burst goes out that waits, or nil.
  def bundle_due_at
    deliveries.pending.where(bundle_at: Time.current..).minimum(:bundle_at)
  end

  # postie still takes every event, and its deliveries wait here. Neither of these two may lock this row FOR UPDATE:
  # a webhook that arrives then would skip this connection. An old transform that no longer runs stops neither.
  def pause
    update_attribute(:paused_at, Time.current) unless paused?
  end

  # What waited goes out, oldest first, and has its 3 days from now.
  def resume
    return unless paused?

    transaction do
      update_attribute(:paused_at, nil)
      Delivery.make_due(deliveries, give_up_at: Delivery::GIVE_UP_AFTER.from_now)
    end
    destination.line_up
  end

  def bundles?
    bundle_over? && Transform.bundles?(destination.kind)
  end

  # When the next message may go, if a burst is on: as many as a person wants to see one by one went out a short
  # time ago. What comes until then goes together. A destination with a slow pace needs its own time for that many.
  def next_bundle_at
    return unless bundles?

    within = [ bundle_within, destination.seconds_for(bundle_over) ].max.seconds
    bundle_due_at ||
      deliveries.where(delivered_at: within.ago..).order(delivered_at: :desc).offset(bundle_over - 1).pick(:delivered_at)&.+(within)
  end

  private
    def change_lines
      destination.line_up if Delivery.make_due(deliveries).positive?
    end

    def transform_runs
      error = Transform.validate(transform, destination.kind)
      errors.add(:transform, "is invalid. #{error}") if error
    end
end
