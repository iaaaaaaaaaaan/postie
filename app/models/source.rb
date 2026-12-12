class Source < ApplicationRecord
  has_secure_token
  encrypts :token, deterministic: true
  has_many :events
  has_many :connections

  validates :name, presence: true

  RECENT_EVENTS = 50
  RECENT_BYTES = 2.megabytes

  # The newest events whose envelopes fit in RECENT_BYTES together, as the JSON that the editor of a
  # connection gets, where < > & take six bytes each. They load a few at a time, until one does not fit.
  def recent_events
    budget = RECENT_BYTES
    events.limit(RECENT_EVENTS).find_each(order: :desc, batch_size: 10).lazy.take_while { (budget -= it.envelope.to_json.bytesize) >= 0 }.to_a
  end
end
