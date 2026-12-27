# Where a connection sends. A kind of destination is two things with one name: a class here, with its
# setup, its request and the reading of its answers, and an entry in app/javascript/transform/edges.js,
# with what the editor of a connection needs. The screens draw both as they are.
class Destination < ApplicationRecord
  include Deletable, Line, MadeOnce, Nameable, OverHttp, Recorded, Setup

  KINDS = %w[ Slack Discord Http ]

  # What a delivery sends: an id that stays the same on every try, the payload, and the event it came from.
  Message = Data.define(:id, :payload, :event)
  Exchange = Data.define(:request_line, :request_headers, :request_body, :response_code, :response_body, :error)
  Delivered = Data.define(:exchange)
  Rejected = Data.define(:exchange)
  Retry = Data.define(:exchange, :wait)

  # No payload makes a request, because something is wrong with the setup of the destination, which this says in words.
  class Unready < StandardError; end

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

  # The formats that end in the markup of a chat.
  CHAT_FORMATS = %w[ link localTime ]

  # What the editor of a connection has to know of a kind: the field of a Send, whether a program reads the message and not a
  # person, and whom a message can call there.
  def self.field
    "text"
  end

  def self.for_program?
    false
  end

  def self.mentions
  end

  def self.calls?(token)
    mentions.present? && mentions.call?(token)
  end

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

  # Whether the words for a refusal say how to repair it, so nothing more general has to follow them.
  def says_repair?(answer) = false

  # Whether requests carry a signature, made with a signing_secret that a person gives to the other side.
  def signed? = false

  # The request that postie would send for an event, with a transform, saved or not, or why it would send none. The editor of a
  # connection knows by itself when the flow skips the event.
  def preview_event(event, transform)
    case Transform.run_event(Transform.parse(transform), event, kind)
    in Transform::Sent(payload:) then { request: preview(Message.new(id: "postie-…", payload:, event:)) }
    in Transform::Skipped then {}
    in Transform::Failed(message:) then { error: message }
    end
  rescue Unready => error
    { error: error.message }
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

  def belongings
    [ Delivery.where(connection: connections) ]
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
    when :url then Change::Side.address(value)
    else Change::Side::TYPED
    end
  end

  private
    def words_for(name, value)
      name == "type" ? title : super
    end
end
