# Where a connection sends. A kind of destination is two things with one name: a class here, with its
# setup, its request and the reading of its answers, and an entry in app/javascript/transform/edges.js,
# with what the editor of a connection needs. The screens draw both as they are.
class Destination < ApplicationRecord
  include Deletable, Nameable, Recorded, Setup

  KINDS = %w[ Slack Discord Teams GoogleChat Telegram Matrix Mattermost Mail GithubIssues Linear Sqs S3 Http ]

  # What a delivery sends: an id that stays the same on every try, the payload, the event it came from, the
  # conversation it joins, if any, and the time before which no try of it can have gone out.
  Message = Data.define(:id, :payload, :event, :conversation, :since) do
    def initialize(event:, conversation: nil, since: event.created_at, **) = super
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
  records_changes shows: %i[ name type ], hides: %i[ config ]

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

  # Whether a conversation is one issue, which every connection of a source and every test of one shares.
  def self.tracker? = false

  # What this kind mentions a person by, as a Handle::Kind, or nil when it cannot mention anyone.
  def self.handle = nil

  # Why no destination of this kind can send now, in words, or nil.
  def self.obstacle = nil

  delegate :kind, :title, :who, to: :class

  # Whether the other side refused a message only because it has that event already.
  def has_event?(message, exchange) = false

  # Whether requests carry a signature, made with a signing_secret that a person gives to the other side.
  def signed? = false

  def goes_along
    Connection.where(destination: self).includes(:source, :destination)
  end

  # The change log knows the fields one by one.
  def setup_values
    { **super.except("config"), **config.compact_blank }
  end

  # Of the config, the log shows a field that the form shows, unless postie keeps it out of its own log: that can be a
  # credential, as an access key ID is. What is no field, such as a signing_secret, stays hidden too.
  def side_of(name, value)
    field = fields.find { it.name.to_s == name }
    return super if field.nil? || field.secret || field.as == :password || value.nil?

    case field.as
    when :url, :email then Change::Side.address(value)
    when :select then Change::Side.whole(value, field.choices.fetch(value, value))
    else filtered?(name) ? Change::Side::SECRET : Change::Side.whole(value)
    end
  end

  private
    def words_for(name, value)
      name == "type" ? title : super
    end

    def filtered?(name)
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      filter.filter("destination" => { name => "shown" }) != { "destination" => { name => "shown" } }
    end
end
