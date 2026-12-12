class Source < ApplicationRecord
  has_secure_token
  encrypts :token, deterministic: true
  has_many :events
  has_many :connections

  validates :name, presence: true
end
