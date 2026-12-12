class User < ApplicationRecord
  has_secure_password validations: false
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

  # The first sign-in with OpenID Connect links the user with the verified email address to the subject. Later sign-ins find the user by the subject alone.
  def self.authenticate_by_oidc(issuer:, subject:, email_address:, email_verified:)
    transaction do
      if user = lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
        user unless user.deactivated_at?
      elsif email_verified == true
        active.lock.find_by(email_address:, oidc_subject: nil)&.tap { it.update!(oidc_issuer: issuer, oidc_subject: subject) }
      end
    end
  end

  def deactivate
    transaction do
      update!(deactivated_at: Time.current)
      sessions.destroy_all
    end
  end

  def reactivate
    update!(deactivated_at: nil)
  end
end
