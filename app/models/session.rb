class Session < ApplicationRecord
  LIFETIME = 7.days

  belongs_to :user

  scope :live, -> { where(created_at: LIFETIME.ago..).joins(:user).merge(User.active) }
end
