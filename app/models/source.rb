class Source < ApplicationRecord
  has_secure_token
  encrypts :token, deterministic: true
  has_many :events

  validates :name, presence: true
end
