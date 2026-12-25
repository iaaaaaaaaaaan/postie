# What a person has to repair before deliveries arrive again, at a destination or at a connection. All that fails for the
# same reason at the same place shares one, from the first failure until each of them arrived or nobody needs it any more.
#
#   credential  the destination refuses the credential of postie
#   setup       the destination does not take what postie sends, such as a URL where nothing is any more
#   outage      the destination is down, or was it so long that postie gave up. While it is down, the outage lasts as long as
#               something waits for it. It keeps when the destination answered again.
#   message     the transform of the connection makes no message, or one that the destination cannot take
#   large       the event is too large for any transform of the connection
#   moved       the connection failed at another destination before it got the one that it has
class Cause < ApplicationRecord
  belongs_to :destination, optional: true
  belongs_to :connection, optional: true
  has_many :deliveries
  has_many :checks, -> { order(:id) }, inverse_of: :cause

  enum :reason, %w[ credential setup outage message large moved ].index_by(&:itself)

  # Another try gets the same answer for these, for as long as nobody repairs the place. An outage can end by itself, and what
  # moved has another destination now.
  LASTING = %w[ credential setup message large ]

  # What a person can change at a place without repairing anything.
  NO_REPAIR = %w[ name source_id paused_at bundle_over bundle_within ]

  scope :unsettled, -> { where(settled_at: nil) }
  scope :settled, -> { where.not(settled_at: nil) }
  scope :over, -> {
    where.not(Delivery.unsettled.where("deliveries.cause_id = causes.id").arel.exists)
      .where.not(id: outage.joins(:destination).merge(Destination.down).where(Delivery.waiting.joins(:connection).where("connections.destination_id = causes.destination_id").arel.exists).select(:id))
  }

  class << self
    # The unsettled cause of this reason at this place, also when two deliveries fail at the same moment. Nil when someone is
    # deleting the place: that person waits for this delivery, so it does not wait for them.
    def behind(reason, place, since: Time.current)
      return unless place.class.lock("FOR KEY SHARE SKIP LOCKED").exists?(place.id)

      key = place.is_a?(Connection) ? :connection : :destination
      row = upsert({ "#{key}_id": place.id, reason:, since: }, unique_by: :"index_causes_unsettled_of_#{key}",
        on_duplicate: Arel.sql("since = LEAST(causes.since, excluded.since)"), returning: :id)
      find(row.first["id"])
    end

    # Ends those that are over. The lock comes first, because a delivery can fail for that cause at this moment, and one
    # at a time, because a bundle can hold one while its message is on its way.
    def settle
      unsettled.order(:id).ids.each do |id|
        transaction do
          unscoped.where(id:).over.update_all(settled_at: Time.current) if unscoped.unsettled.lock("FOR NO KEY UPDATE").exists?(id)
        end
      end
    end

    # What a lost job or a deleted connection left behind.
    def recover
      Check.recover
      follow_connections
      Delivery.failed.where(cause: unsettled).dismiss_copies
      settle
    end

    # What failed at a destination goes to another one once its connection does. One that a check sends now stays until later.
    def follow_connections(deliveries = Delivery.all)
      strays = deliveries.failed.joins(:cause, :connection).where("causes.destination_id <> connections.destination_id")

      strays.group(:connection_id).minimum("causes.since").each do |id, since|
        transaction do
          cause = behind(:moved, Connection.find(id), since:) or next
          gone = strays.where(connection_id: id).lock("FOR UPDATE OF deliveries SKIP LOCKED").select(:id)
          Delivery.where(id: gone).update_all(cause_id: cause.id)
        end
      end
    end
  end

  # Where a person repairs it.
  def place
    destination || connection
  end

  # What a person edits to repair it, or nil: no transform takes an event that is too large, what moved is repaired, and
  # postie's sign-in at a mail server is in no destination.
  def editable
    place unless large? || moved? || (credential? && destination.class.sign_in)
  end

  # Whether to repair comes before to send again: the next try would get the same answer. What the server had no memory for needs
  # no other message.
  def repair_first?
    lasting? && !repaired? && !out_of_memory?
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
    repair_first? ? (:repair if editable) : :send
  end

  # Whoever changed the place after the last failure repaired it, as far as postie can tell. Most were not, and then nothing
  # looks at the deliveries, of which there can be many.
  def repaired?
    changed_at = Change.updated.where(subject: place, created_at: since..).newest_first.find { |change| (change.aspects.map(&:name) - NO_REPAIR).any? }&.created_at

    changed_at.present? && !failed_since?(changed_at)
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
    deliveries.failed.dismiss_copies
    Cause.where(id:).settle

    reload.obstacle || (:checking unless Check.start(cause: self, user: by))
  end

  # What a check can send, oldest first. While the destination is down, that is also what waits for it.
  def candidates
    failed = deliveries.failed.where.not(connection: Connection.paused)
    candidates = outage? && destination.down? ? failed.or(Delivery.waiting.where(connection: destination.connections)) : failed

    candidates.order(:id)
  end

  # What goes out once a message of a check arrived: what the cause failed, and while its destination is down, what waits for
  # it, which the answer lets go. What waits for a paused connection stays.
  def followers
    failed = deliveries.failed.where.not(connection: Connection.paused)
    target.down? ? failed.or(Delivery.waiting.where(connection: target.connections)) : failed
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
    # A delivery, or a check, which leaves its delivery as it was.
    def failed_since?(time)
      checks.where.not(error: nil).exists?(ended_at: time..) || deliveries.failed.exists?(updated_at: time..)
    end

    def out_of_memory?
      message? && deliveries.failed.where("last_error IS DISTINCT FROM ?", Transform::OUT_OF_MEMORY).none?
    end
end
