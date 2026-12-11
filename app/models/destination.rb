class Destination < ApplicationRecord
  Delivered = Data.define
  Skipped = Data.define
  Rejected = Data.define(:reason)

  serialize :config, coder: JSON, type: Hash
  encrypts :config

  validates :name, presence: true
end
