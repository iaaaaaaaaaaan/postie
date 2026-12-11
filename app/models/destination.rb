class Destination < ApplicationRecord
  serialize :config, coder: JSON, type: Hash
  encrypts :config

  validates :name, presence: true
end
