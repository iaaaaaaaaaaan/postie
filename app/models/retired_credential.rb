# A URL or a signing secret that a source replaced, and that works for some time still, so that the sender can move to the
# new one without a gap.
class RetiredCredential < ApplicationRecord
  include Recorded

  belongs_to :source

  encrypts :token, deterministic: true
  encrypts :signing_secret
  records_changes of: :source, shows: %i[ works_until ], hides: %i[ token signing_secret ], skips: %i[ source_id ]

  scope :working, -> { where(works_until: Time.current..) }
  scope :urls, -> { where.not(token: nil) }
  scope :secrets, -> { where.not(signing_secret: nil) }

  # A request that only this secret lets in must not pass any longer than it does.
  after_create_commit -> { ExpireRetiredCredentialsJob.set(wait_until: works_until).perform_later }, if: :signing_secret
  after_destroy -> { source.recheck_refused_requests }, if: :signing_secret

  def self.expire
    where(works_until: ...Time.current).find_each(&:destroy!)
  end

  # The events that came by it.
  def events
    source.events.where(token ? { old_url_id: id } : { old_secret_id: id })
  end

  def thing
    token ? source.token_name : "secret"
  end

  # The secret itself is no part of it, only how long it works.
  def setup_values
    { thing.downcase => works_until }
  end

  def label_for(_) = "Old #{thing}"

  def side_of(_, time)
    time ? Change::Side.word(time.strftime("works until %H:%M UTC on %B %-d")) : Change::Side::NOTHING
  end
end
