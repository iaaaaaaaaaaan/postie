# Where a connection sends. A kind of destination is two things with one name: a class here, with its
# setup, its request and the reading of its answers, and an entry in app/javascript/transform/edges.js,
# with what the editor of a connection needs. The screens draw both as they are.
class Destination < ApplicationRecord
  include Setup

  KINDS = %w[ Slack Http ]

  # What a delivery sends: an id that stays the same on every try, the payload, and the event it came from.
  Message = Data.define(:id, :payload, :event)
  Exchange = Data.define(:request_line, :request_headers, :request_body, :response_code, :response_body, :error)
  Delivered = Data.define(:exchange)
  Rejected = Data.define(:exchange)
  Retry = Data.define(:exchange, :wait)

  # A payload that makes no request, with the reason in words.
  class Unsendable < StandardError; end

  serialize :config, coder: JSON, type: Hash
  encrypts :config

  validates :name, presence: true

  class << self
    def kinds = KINDS.map { const_get(it) }
    def kind = name.demodulize.underscore
    def find_kind(kind) = kinds.find { it.kind == kind } || raise(ActiveRecord::RecordNotFound, "postie has no such kind of destination.")

    # One form and one set of params for every kind.
    def model_name = equal?(Destination) ? super : Destination.model_name
  end

  # What a good answer means: the message is there, unless a kind knows only that the other side took it.
  def self.taken = "delivered"

  delegate :kind, :title, :who, to: :class

  # Whether requests carry a signature, made with a signing_secret that a person gives to the other side.
  def signed? = false
end
