# A URL or a signing secret that a source replaced, and that works for some time still, so that the sender can move to the
# new one without a gap.
class RetiredCredential < ApplicationRecord
  USED_WITHIN = 1.hour # an event that came by it this recently shows that a sender still uses it

  belongs_to :source

  encrypts :token, deterministic: true
  encrypts :signing_secret

  scope :working, -> { where(works_until: Time.current..) }
  scope :urls, -> { where.not(token: nil) }
  scope :secrets, -> { where.not(signing_secret: nil) }

  after_destroy -> { source.recheck_refused_requests }, if: :signing_secret
  after_destroy -> { Change.record(source, "updated", "old_#{thing.downcase}" => nil) }

  def self.expire
    where(works_until: ...Time.current).find_each(&:destroy!)
  end

  # The events that came by it.
  def events
    source.events.where(token ? { old_url_id: id } : { old_secret_id: id })
  end

  # How many events came by it, and when the last one came.
  def uses
    @uses ||= [ events.count, events.maximum(:created_at) ]
  end

  def still_used?
    uses.last&.after?(USED_WITHIN.ago) || false
  end

  def thing
    token ? "URL" : "secret"
  end
end
