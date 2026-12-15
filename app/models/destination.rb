class Destination < ApplicationRecord
  Exchange = Data.define(:request_body, :response_code, :response_body, :error)
  Delivered = Data.define(:exchange)
  Rejected = Data.define(:exchange)
  Retry = Data.define(:exchange, :wait)

  serialize :config, coder: JSON, type: Hash
  encrypts :config

  validates :name, presence: true
end
