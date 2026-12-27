module Source::Rotation
  extend ActiveSupport::Concern

  KEEPS = { "hour" => 1.hour, "day" => 1.day, "week" => 7.days, "none" => nil }

  included do
    has_many :retired_credentials
  end

  class_methods do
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

  # The lock waits for a person who turns the check off.
  def paste_signing_secret(secret, keep: nil)
    with_lock("FOR NO KEY UPDATE") do
      assign_attributes(signing_secret: secret, signing_secret_made: false)

      if valid?(:signing_secret)
        retire({ signing_secret: signing_secret_in_database }, keep) if signing_secret_changed?
        save!
      else
        false
      end
    end
  end

  def remake_signing_secret(keep: nil)
    with_lock("FOR NO KEY UPDATE") do
      if signing_secret_made?
        retire({ signing_secret: }, keep) unless secret_waits?
        update!(signing_secret: signer.signature.new_secret)
      else
        false
      end
    end
  end

  def sender_has_secret?
    last = last_from_sender

    last.present? && !signed_with_another? && signed_with_latest_secret?(last)
  end

  private
    def signed_with_latest_secret?(event)
      event.signature_check == signature_check && event.old_secret_id.nil? && !secret_changed_since?(event.created_at)
    end

    def secret_changed_since?(time)
      changes = Change.updated.where(subject: self, created_at: time..)
      changes.any? { |change| change.aspects.any? { |aspect| aspect.name == "signing_secret" } }
    end

    def retire(credential, keep)
      retired_credentials.create!(works_until: keep.from_now, **credential) if keep
    end
end
