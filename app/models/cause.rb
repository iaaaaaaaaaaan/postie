# What a person has to repair before deliveries arrive again, at a destination or at a connection. All that fails for
# the same reason at the same place shares one, from the first failure until each of them arrived or nobody needs it
# any more.
#
#   credential  the destination refuses the credential of postie
#   setup       the destination does not take what postie sends, such as a URL where nothing is any more
#   outage      the destination is down, or was it so long that postie gave up. While it is down, the outage lasts as
#               long as something waits for it. It keeps when the destination answered again.
#   message     the transform of the connection makes no message, or one that the destination cannot take
#   memory      the server had too little memory for the transform of a large event
#   large       the event is too large for any transform of the connection
#   moved       the connection failed at another destination before it got the one that it has
class Cause < ApplicationRecord
  include Alerts

  belongs_to :project, default: -> { place.project }
  belongs_to :destination, optional: true
  belongs_to :connection, optional: true
  has_many :deliveries, -> { staying }
  has_many :checks, -> { order(:id) }, inverse_of: :cause

  enum :reason, %w[ credential setup outage message memory large moved ].index_by(&:itself)

  # Another try gets the same answer for these, for as long as nobody repairs the place. An outage can end by itself,
  # the server can have more memory next time, and what moved has another destination now.
  LASTING = %w[ credential setup message large ]

  # What a person can change at a place without repairing anything.
  NO_REPAIR = %w[ name source_id paused_at deletes_at ]

  scope :unsettled, -> { where(settled_at: nil) }
  scope :settled, -> { where.not(settled_at: nil) }
  scope :over, -> {
    failed_for_it = Delivery.unsettled.where("deliveries.cause_id = causes.id")
    waits_there = Delivery.waiting.joins(:connection).where("connections.destination_id = causes.destination_id")
    outages_now = outage.joins(:destination).merge(Destination.down).where(waits_there.arel.exists)

    where.not(failed_for_it.arel.exists).where.not(id: outages_now.select(:id))
  }

  class << self
    # The unsettled cause of this reason at this place, also when two deliveries fail at the same moment. Nil when the
    # place is deleted.
    def behind(reason, place, since: Time.current)
      transaction do
        find_or_create_at(place, reason, since) if place.class.lock.exists?(place.id)
      end
    end

    # Ends those that are over.
    def settle
      count = unsettled.over.update_all(settled_at: Time.current)
      AlertJob.perform_later if count.positive?
    end

    # What a lost job or a deleted connection left behind.
    def recover
      Check.recover
      follow_connections
      settle
    end

    # What failed at a destination goes to another one once its connection does. One that a check sends now stays
    # until later.
    def follow_connections(deliveries = Delivery.all)
      moved_away = "causes.destination_id <> connections.destination_id"
      strays = deliveries.failed.joins(:cause, :connection).where(moved_away)

      strays.group(:connection_id).minimum("causes.since").each do |id, since|
        transaction do
          cause = behind(:moved, Connection.find(id), since:)
          gone = strays.where(connection_id: id).unclaimed.select(:id)
          Delivery.where(id: gone).update_all(cause_id: cause.id) if cause
        end
      end
    end

    private
      def find_or_create_at(place, reason, since)
        key = place.is_a?(Connection) ? :connection_id : :destination_id
        cause = unsettled.lock.find_or_create_by!(key => place.id, reason:) { |new_cause| new_cause.since = since }

        cause.update!(since:) if since < cause.since
        cause
      end
  end

  # As in "#deploys does not take what postie sends"
  def title
    case reason
    when "credential"
      "#{target.name} refuses postie's credential"
    when "setup"
      "#{target.name} does not take what postie sends"
    when "outage"
      target.down? ? "#{target.name} is down" : "#{target.name} was down too long"
    when "message"
      "#{connection.name} cannot send some events"
    when "memory"
      "#{connection.name} ran out of memory"
    when "large"
      "#{connection.name} cannot send events this large"
    when "moved"
      "#{connection.name} has not sent what failed before it came here"
    else
      raise ArgumentError, "no title for #{reason}"
    end
  end

  # Where a person repairs it.
  def place
    destination || connection
  end

  # What a person edits to repair it, or nil: no transform takes an event that is too large, memory is for the server,
  # and what moved is repaired.
  def editable
    place unless large? || memory? || moved?
  end

  # Whether to repair comes before to send again: the next try would get the same answer.
  def repair_first?
    lasting? && !repaired?
  end

  # Whether its connection leads again to where it failed.
  def moved_back?
    moved? && deliveries.failed.distinct.pluck(:destination_id) == [ target.id ]
  end

  def lasting?
    reason.in?(LASTING)
  end

  # Whether an answer says what is wrong, so that the last try of each delivery has it.
  def refusal?
    credential? || setup?
  end

  # What a person presses first to end it, :repair or :send, or nil when nothing in postie ends it.
  def first_press
    if repair_first?
      :repair if editable
    else
      :send
    end
  end

  # Whoever changed the place after the last failure repaired it, as far as postie can tell. Most were not, and then
  # nothing looks at the deliveries, of which there can be many.
  def repaired?
    changes = Change.updated.where(subject: place, created_at: since..).newest_first
    repair = changes.find { |change| (change.columns.keys - NO_REPAIR).any? }

    repair.present? && !failed_since?(repair.created_at)
  end

  # Where its deliveries go.
  def target
    destination || connection.destination
  end

  def failing_connections
    Connection.where(id: deliveries.failed.select(:connection_id)).includes(:source, :destination).order(:id)
  end

  # Why no check can go out now, or nil: no try can send it (:large), nothing needs one any more (:over), all of it is
  # :paused, or :throttled.
  def obstacle
    if large?
      :large
    elsif candidates.none?
      deliveries.failed.any? ? :paused : :over
    elsif target.throttled?
      :throttled
    end
  end

  # Sends one message, and once it arrived all the others. Gives why not, when it cannot.
  def check(by:)
    Cause.where(id:).settle

    reload.obstacle || (:checking unless Check.start(cause: self, user: by))
  end

  # What a check can send, oldest first. While the destination is down, that is also what waits for it.
  def candidates
    candidates = outage? && destination.down? ? failed_or_waiting : failed_and_not_paused
    candidates.order(:id)
  end

  # A message that arrived lets the others follow, as what waits for a paused connection does when someone resumes it.
  def send_rest(user)
    deliveries.failed.send_again(by: user)
  end

  # Lets go of what failed until then, when the person saw it.
  def dismiss(by:, failed_until:)
    deliveries.failed.where(updated_at: ..failed_until).dismiss(by:)
  end

  private
    def failed_and_not_paused
      deliveries.failed.where.not(connection: Connection.paused)
    end

    def failed_or_waiting
      failed_and_not_paused.or(Delivery.waiting.staying.where(connection: target.connections))
    end

    # A delivery, or a check, which leaves its delivery as it was.
    def failed_since?(time)
      checks.where.not(error: nil).exists?(ended_at: time..) || deliveries.failed.exists?(updated_at: time..)
    end
end
