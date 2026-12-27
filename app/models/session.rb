class Session < ApplicationRecord
  LIFETIME = 7.days

  belongs_to :user

  attribute :id, default: -> { SecureRandom.uuid }

  enum :signed_in_with, %w[ password sso ].index_by(&:itself)

  scope :live, -> { where(created_at: LIFETIME.ago..).joins(:user).merge(User.active) }

  # With SSO on, a password session has ended, unless it is the owner's.
  def self.resume(id)
    live.find_by(id:)&.then { it unless it.password? && it.user.under_sso? }
  end
end
