class Destination < ApplicationRecord
  Delivered = Data.define
  Rejected = Data.define(:reason)
  Retry = Data.define(:reason, :wait)

  serialize :config, coder: JSON, type: Hash
  encrypts :config

  validates :name, presence: true
end
