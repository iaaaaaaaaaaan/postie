# A new URL or a new signing secret for a source. The old one stops at once, or works for some time still.
module Source::Rotation
  extend ActiveSupport::Concern

  KEEPS = { "hour" => 1.hour, "day" => 1.day, "week" => 7.days, "none" => nil }

  included do
    has_many :retired_credentials
  end

  class_methods do
    # The source of a URL, and the old URL of the source when it is one.
    def at(token)
      source = find_by(token:)
      old_url = RetiredCredential.working.find_by(token:) unless source

      [ source || old_url&.source, old_url ]
    end
  end

  def replace_token(keep: nil)
    with_lock("FOR NO KEY UPDATE") do
      retire({ token: }, keep)
      regenerate_token
    end
  end

  # Takes the secret that the sender made. Nobody can read it back. The lock waits for a person who turns the check off.
  def paste_signing_secret(secret, keep: nil)
    with_lock("FOR NO KEY UPDATE") do
      assign_attributes(signing_secret: secret, signing_secret_made: false)
      next false unless valid?(:signing_secret)

      retire({ signing_secret: signing_secret_in_database }, keep) if signing_secret_changed?
      save!
    end
  end

  # Makes another secret in place of one that postie made. Of one that waits, nothing works that could go on.
  def remake_signing_secret(keep: nil)
    with_lock("FOR NO KEY UPDATE") do
      next false unless signing_secret_made?

      retire({ signing_secret: }, keep) unless secret_waits?
      update!(signing_secret: signer.signature.new_secret)
    end
  end

  # Whether the sender has the secret that postie made last, as far as its last event tells. It has none that was made after that,
  # whatever became of the old one.
  def sender_has_secret?
    last = last_from_sender
    return false if last.nil? || signed_with_another? || last.old_secret_id || last.signature_check != signature_check

    Change.updated.where(subject: self, created_at: last.created_at..).none? { |change| change.aspects.any? { it.name == "signing_secret" } }
  end

  private
    def retire(credential, keep)
      retired_credentials.create!(works_until: keep.from_now, **credential) if keep
    end
end
