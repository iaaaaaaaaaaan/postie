# Where a connection sends. A kind of destination is two things with one name: a class here, with its
# setup, its request and the reading of its answers, and an entry in app/models/transform/edges.js, with how a flow
# writes a message to it. The screens draw both as they are.
class Destination < ApplicationRecord
  include Deletable, Line, MadeOnce, Nameable, OverHttp, Recorded, Setup

  KINDS = %w[ Slack Discord Http ]

  # What a delivery sends: an id that stays the same on every try, the payload, and the event it came from.
  Message = Data.define(:id, :payload, :event)
  Exchange = Data.define(:request_line, :request_headers, :request_body, :response_code, :response_body, :error)

  class Outcome < Data.define(:exchange, :wait)
    def initialize(exchange:, wait: nil)
      super
    end

    def delivered?
      false
    end

    def rejected?
      false
    end

    def retry?
      false
    end
  end

  class Delivered < Outcome
    def delivered?
      true
    end
  end

  class Rejected < Outcome
    def rejected?
      true
    end
  end

  class Retry < Outcome
    def retry?
      true
    end
  end

  store :config, coder: JSON
  encrypts :config
  records_changes(
    undoes: %i[ name deletes_at ],
    skips: %i[ health failures failing_since last_answer next_turn_at ]
  )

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

  belongs_to :project, default: -> { Current.project }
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

  # The request that postie would send for an event, with a transform, saved or not, or why it would send none.
  def preview_event(event, transform)
    case Transform.run_event(Transform.parse(transform), event, kind)
    in Transform::Sent(payload:) then { request: preview(Message.new(id: "postie-…", payload:, event:)) }
    in Transform::Skipped then {}
    in Transform::Failed(message:) then { error: message }
    end
  end

  # One of the same kind and name, with the same in each field of the form. The database cannot compare what is encrypted.
  def twin
    self.class.staying.where(name:).where.not(id:).find { |other| fields.all? { other.public_send(it.name).presence == public_send(it.name).presence } }
  end

  # One that is deleted, as the change log has it: with its kind and its name, for what went there before.
  def self.gone(id)
    deletion = Change.newest_first.find_by(subject_type: polymorphic_name, subject_id: id)
    kind = kinds.find { |kind| kind.name == deletion&.details&.dig("type") } || Destination::Http

    kind.new(id:, name: deletion&.subject_name || "A deleted destination").tap(&:readonly!)
  end

  def goes_along
    connections.where(deletes_at: nil).includes(:source, :destination)
  end

  def belongings
    [ Delivery.where(connection: connections) ]
  end

  private
    # Which fields of its form changed, and nothing of what is in them. A deletion keeps the kind for Destination.gone.
    def change_details
      details = super.except("config")
      details["type"] = type if deleted_now?
      details.merge(changed_fields.to_h { |field| [ "config.#{field}", nil ] })
    end

    def changed_fields
      before, after = saved_change_to_config || [ {}, {} ]
      (before.keys | after.keys).reject { |field| before[field].presence == after[field].presence }
    end
end
