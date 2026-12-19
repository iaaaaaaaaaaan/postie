class Delivery < ApplicationRecord
  GIVE_UP_AFTER = 3.hours
  LOST_AFTER = 5.minutes

  belongs_to :event
  belongs_to :connection
  has_many :attempts, -> { order(:id) }, inverse_of: :delivery

  enum :status, %w[ pending delivered skipped failed ].index_by(&:itself)

  include Wired

  attribute :next_attempt_at, default: -> { Time.current }

  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  def self.recover
    pending.where(next_attempt_at: ...LOST_AFTER.ago).find_each { DeliveryJob.perform_later(it.id) }
  end

  def deliver
    return give_up if give_up_at.past?

    case Transform.run(connection.transform, event.envelope, connection.destination.kind)
    in Transform::Sent(payload:, thread:)
      post payload, thread
    in Transform::Skipped
      update!(status: :skipped, last_error: nil)
    in Transform::Failed(message:)
      update!(status: :failed, last_error: message)
    end
  rescue Destination::Unsendable => error
    update!(status: :failed, last_error: error.message)
  end

  private
    def post(payload, thread)
      message = Destination::Message.new(id: "postie-#{id}", payload:, event:)
      sent_at = Time.current
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
      outcome = Conversation.join(connection, thread) do |conversation|
        Deadline.within(connection.destination.class.time_limit) { connection.destination.deliver(message.with(conversation:)) }
      end
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) - started
      record(sent_at:, duration:, **outcome.exchange.to_h)

      case outcome
      in Destination::Delivered
        update!(status: :delivered, delivered_at: Time.current, last_error: nil)
      in Destination::Rejected
        update!(status: :failed, last_error: nil)
      in Destination::Retry(wait:)
        retry_at Time.current + (wait || backoff)
      end
    end

    # In a savepoint, because a refused row would otherwise roll back the delivery, and postie would send the message again.
    def record(**attempt)
      transaction(requires_new: true) do
        attempts.create!(attempt)
        attempts.reorder(id: :desc).offset(Attempt::KEPT).delete_all
      end
    rescue => error
      logger.error "The attempt of delivery #{id} was not kept: #{error.class}"
    end

    def retry_at(time)
      if time > give_up_at
        give_up
      else
        update!(next_attempt_at: time, last_error: nil)
        DeliveryJob.set(wait_until: time).perform_later(id)
      end
    end

    def give_up
      update!(status: :failed, last_error: "postie gave up.")
    end

    def backoff
      (Time.current - created_at).seconds.clamp(1.minute, 30.minutes)
    end

    def give_up_at
      created_at + GIVE_UP_AFTER
    end
end
