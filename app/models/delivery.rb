class Delivery < ApplicationRecord
  GIVE_UP_AFTER = 3.hours
  LOST_AFTER = 5.minutes

  belongs_to :event
  belongs_to :connection

  enum :status, %w[ pending delivered skipped failed ].index_by(&:itself)

  attribute :next_attempt_at, default: -> { Time.current }
  attribute :give_up_at, default: -> { GIVE_UP_AFTER.from_now }

  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  def self.recover
    pending.where(next_attempt_at: ...LOST_AFTER.ago).find_each { DeliveryJob.perform_later(it.id) }
  end

  def deliver
    return give_up(last_error) if give_up_at.past?

    case Transform.run(connection.transform, event.envelope)
    in Transform::Sent(payload:)
      post payload
    in Transform::Skipped
      update!(status: :skipped, last_error: nil)
    in Transform::Failed(message:)
      update!(status: :failed, last_error: message)
    end
  end

  private
    def post(payload)
      case connection.destination.deliver(payload)
      in Destination::Delivered
        update!(status: :delivered, delivered_at: Time.current, last_error: nil)
      in Destination::Rejected(reason:)
        update!(status: :failed, last_error: reason)
      in Destination::Retry(reason:, wait:)
        retry_at Time.current + (wait || backoff), reason
      end
    end

    def retry_at(time, reason)
      if time > give_up_at
        give_up reason
      else
        update!(next_attempt_at: time, last_error: reason)
        DeliveryJob.set(wait_until: time).perform_later(id)
      end
    end

    def give_up(reason)
      update!(status: :failed, last_error: [ "postie gave up.", reason ].compact.join(" "))
    end

    def backoff
      (Time.current - trying_since).seconds.clamp(1.minute, 30.minutes)
    end

    def trying_since
      give_up_at - GIVE_UP_AFTER
    end
end
