class Source < ApplicationRecord
  has_secure_token
  encrypts :token, deterministic: true

  validates :name, presence: true
end
