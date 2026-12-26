# Where a connection sends. A kind of destination is two things with one name: a class here, with its
# setup, its request and the reading of its answers, and an entry in app/javascript/transform/edges.js,
# with what the editor of a connection needs. The screens draw both as they are.
class Destination < ApplicationRecord
  include Deletable, Line, MadeOnce, Nameable, Recorded, Setup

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

  # A payload that makes no request, with the reason in words. Unready is when no payload would make one, because the setup of
  # the destination lacks something.
  class Unsendable < StandardError; end
  class Unready < Unsendable; end

  serialize :config, coder: JSON, type: Hash
  encrypts :config
  records_changes names: %i[ name ], shows: %i[ type ], hides: %i[ config ], skips: %i[ health failures failing_since last_answer next_turn_at ]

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

  # How a person repairs a credential that the other side refuses, in words, when that is not in the destination.
  def self.sign_in = nil

  # Whether a message carries the ID of its delivery, the same on every try, so that a repeat can be told. A chat message
  # carries none.
  def self.ids? = true

  has_many :causes

  delegate :kind, :title, :who, to: :class

  # What a person has to repair after a refusal, as the reason of a Cause.
  def fault_in(answer)
    fault(answer.response_code, answer.response_body)
  end

  # What came back when a message did not arrive.
  def complaint(answer)
    answer.error || explain(answer.response_code, answer.response_body)
  end

  # Whether the other side refused a message only because it has that event already.
  def has_event?(message, exchange) = false

  # Whether requests carry a signature, made with a signing_secret that a person gives to the other side.
  def signed? = false

  # What a transform, saved or not, makes of each event, and for the open one the request that postie would send, as the
  # editor of a connection shows them.
  def preview_events(events, transform, open:)
    transform = Transform.parse(transform)

    events.zip(Transform.run_events(transform, events, kind)).map do |event, outcome|
      result = { id: event.id, logs: outcome.logs }

      case outcome
      in Transform::Sent(payload:, shown:, cut:, missing:, thread:)
        request = preview(preview_message(event, payload, thread, transform)) if event.id == open
        result.merge(status: "send", payload:, shown:, cut:, missing:, thread:, request:)
      in Transform::Skipped
        result.merge(status: "skip")
      in Transform::Failed(message:)
        result.merge(status: "error", message:)
      end
    rescue Unsendable => error
      result.merge(status: "error", message: error.message)
    end
  end

  # One of the same kind and name, with the same in each field of the form. The database cannot compare what is encrypted.
  def twin
    self.class.staying.where(name:).where.not(id:).find { |other| fields.all? { other.public_send(it.name).presence == public_send(it.name).presence } }
  end

  # One that is deleted, as the change log has it: with its kind and its name, for what went there before.
  def self.gone(id)
    change = Change.deleted.newest_first.find_by(subject_type: polymorphic_name, subject_id: id)
    type = change&.aspects&.find { it.name == "type" }&.was&.value

    (kinds.find { it.name == type } || Destination::Http).new(id:, name: change&.subject_name || "A deleted destination").tap(&:readonly!)
  end

  def goes_along
    Connection.where(destination: self).includes(:source, :destination)
  end

  # The change log knows the fields one by one.
  def setup_values
    { **super.except("config"), **config.compact_blank }
  end

  # Of the config, the log keeps what a person picked from a list, and nothing that they typed, whatever the field is for.
  # That holds for the fields of a new kind too.
  def side_of(name, value)
    field = fields.find { it.name.to_s == name }
    return super if field.nil? || field.secret || value.nil?

    case field.as
    when :select then field.choices.key?(value) ? Change::Side.whole(value, field.choices[value]) : Change::Side::TYPED
    when :url, :email then Change::Side.address(value)
    else Change::Side::TYPED
    end
  end

  private
    # As a delivery would send it, with the issue that a tracker has for it, under an ID that stands for the one to come.
    def preview_message(event, payload, thread, transform)
      conversation = Conversation.peek(Connection.new(source: event.source, destination: self, transform:), thread) if self.class.tracker?

      Message.new(id: "postie-…", payload:, event:, conversation:)
    end

    def words_for(name, value)
      name == "type" ? title : super
    end
end
