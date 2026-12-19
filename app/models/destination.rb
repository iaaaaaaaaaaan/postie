# Where a connection sends. A kind of destination is two things with one name: a class here, with its
# setup, its request and the reading of its answers, and an entry in app/javascript/transform/edges.js,
# with what the editor of a connection needs. The screens draw both as they are.
class Destination < ApplicationRecord
  include Setup, Line

  has_many :connections

  after_update_commit :try_now, if: :saved_change_to_config?

  KINDS = %w[ Slack Discord Teams GoogleChat Telegram Matrix Mattermost Mail Http Agent ]

  # What a delivery sends: an id that stays the same on every try, the payload, the event it came from, the conversation
  # it joins, if any, the subscription of an AI agent, and whether it is a test.
  Message = Data.define(:id, :payload, :event, :conversation, :subscription, :test) do
    def initialize(conversation: nil, subscription: nil, test: false, **) = super
  end
  Exchange = Data.define(:request_line, :request_headers, :request_body, :response_code, :response_body, :error)
  # `root` is what a follow-up needs to join the thread of this message, for a kind that has threads.
  Delivered = Data.define(:exchange, :root) { def initialize(exchange:, root: nil) = super }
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

  # Whether a follow-up can join the thread of an earlier message.
  def self.threads? = false

  # What this kind mentions a person by, as a Handle::Kind, or nil when it cannot mention anyone.
  def self.handle = nil

  # Whether the other side picks its sources itself, with a Subscription for each, so that no person connects it.
  def self.subscribes? = false

  # Why no destination of this kind can send now, in words, or nil.
  def self.obstacle = nil

  delegate :kind, :title, :who, to: :class

  # A token that a person has to give to the other side now, because postie cannot show it again, or nil.
  def new_access_token = nil

  # Whether requests carry a signature, made with a signing_secret that a person gives to the other side.
  def signed? = false
end
