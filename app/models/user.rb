class User < ApplicationRecord
  has_secure_password validations: false, reset_token: { expires_in: 24.hours }
  has_many :sessions, dependent: :destroy

  generates_token_for(:password_reset, expires_in: 24.hours) { [ password_salt&.last(10), updated_at ] }

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  validates :email_address, format: { with: URI::MailTo::EMAIL_REGEXP }, uniqueness: true
  validates :password, presence: true, on: :set_password
  validates :password, length: { minimum: 12 }, confirmation: true, allow_nil: true
  validate { errors.add(:password, :password_too_long) if password && password.bytesize > MAX_PASSWORD_LENGTH_ALLOWED }

  scope :active, -> { where(deactivated_at: nil) }
  scope :with_password, -> { where.not(password_digest: nil) }

  def self.create_first(email_address:, password:)
    new(email_address:, password:).save!(context: :set_password) unless exists?
  end

  def self.find_or_link_by_oidc(issuer:, subject:, email_address:, email_verified:)
    transaction do
      if user = lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
        user unless user.deactivated_at?
      elsif email_verified == true
        # A first sign-in of the same subject can link the user while this lookup waits for the lock.
        active.lock.find_by(email_address:, oidc_subject: nil)&.tap { it.update!(oidc_issuer: issuer, oidc_subject: subject) } ||
          active.lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
      end
    end
  end

  def deactivate
    with_lock do
      update!(deactivated_at: Time.current) unless deactivated_at?
      sessions.destroy_all
    end
  end

  def reactivate
    update!(deactivated_at: nil)
  end
end
