module Source::Rotation
  extend ActiveSupport::Concern

  KEEPS = { "hour" => 1.hour, "day" => 1.day, "week" => 7.days, "none" => nil }

  included do
    has_many :retired_credentials
  end

  class_methods do
    def at(token)
      source = working.find_by(token:)
      old_url = RetiredCredential.working.find_by(token:, source: working) unless source

      [ source || old_url&.source, old_url ]
    end
  end

  def replace_token(keep: nil)
    with_lock do
      retire({ token:, aws_account: }, keep)
      self.aws_account = nil
      regenerate_token
    end
  end

  # The lock waits for a person who turns the check off.
  def paste_signing_secret(secret, keep: nil)
    with_lock do
      assign_attributes(signing_secret: secret, signing_secret_made_at: nil)

      if valid?(:signing_secret)
        retire({ signing_secret: signing_secret_in_database }, keep) if signing_secret_changed?
        save!
      else
        false
      end
    end
  end

  def remake_signing_secret(keep: nil)
    with_lock do
      if signing_secret_made_at?
        retire({ signing_secret: }, keep) unless secret_waits?
        update!(signing_secret: signer.signature.new_secret, signing_secret_made_at: Time.current)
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
      event.signature_check == signature_check && event.old_secret_id.nil? &&
        event.created_at.after?(signing_secret_made_at)
    end

    def retire(credential, keep)
      retired_credentials.create!(works_until: keep.from_now, **credential) if keep
    end
end
