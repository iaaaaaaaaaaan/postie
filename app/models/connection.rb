class Connection < ApplicationRecord
  # "More than 5 within a minute" goes as one message.
  BUNDLE_OVER = [ 3, 5, 10, 20 ]
  BUNDLE_WITHIN = { 60 => "a minute", 300 => "5 minutes", 900 => "15 minutes" }

  belongs_to :source
  belongs_to :destination
  has_many :deliveries
  has_one :subscription

  # Those whose deliveries wait, whatever the destination does: for a person, or for the next hour of an AI agent.
  scope :holding, -> { where.not(paused_at: nil).or(where(id: Subscription.holding.select(:connection_id))) }
  scope :taking_events, -> { where.not(id: Subscription.closed.select(:connection_id)) }

  validate :transform_runs, if: :destination
  validate :only_an_agent_subscribes
  validates :bundle_over, inclusion: { in: BUNDLE_OVER }, allow_nil: true
  validates :bundle_within, inclusion: { in: BUNDLE_WITHIN.keys }

  # What waited for the destination before goes to this one.
  after_update_commit :change_lines, if: :saved_change_to_destination_id?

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

  # Where its deliveries wait for their turn.
  def line = subscription || destination

  # Why all its deliveries wait: for an :approval, because it is :paused, because the hour of an agent is :full, or
  # because its line is :throttled, :down or :catching_up. Or nil.
  def hold
    waits_for = subscription&.hold
    return waits_for if waits_for == :approval

    paused? ? :paused : waits_for || (line.health.to_sym unless line.up?)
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
    line.line_up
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
    def change_lines
      Delivery.make_due(deliveries)
      destination.line_up
    end

    # An AI agent asks for a source itself, and a person only decides. So nobody connects one, or moves what it asked for.
    def only_an_agent_subscribes
      if subscription ? persisted? && (source_id_changed? || destination_id_changed?) : destination&.class&.subscribes?
        errors.add(:destination, "is an AI agent, which subscribes to a source by itself")
      end
    end

    def transform_runs
      error = Transform.validate(transform, destination.kind)
      errors.add(:transform, "is invalid. #{error}") if error
    end
end
