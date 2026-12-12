class Delivery < ApplicationRecord
  belongs_to :event
  belongs_to :connection

  enum :status, %w[ pending delivered skipped failed ].index_by(&:itself)

  def deliver
    case Transform.run(connection.transform, event.envelope)
    in Transform::Sent(payload:)
      post payload
    in Transform::Skipped
      update!(status: :skipped)
    in Transform::Failed(message:)
      update!(status: :failed, last_error: message)
    end
  end

  private
    def post(payload)
      case connection.destination.deliver(payload)
      in Destination::Delivered
        update!(status: :delivered, delivered_at: Time.current)
      in Destination::Rejected(reason:)
        update!(status: :failed, last_error: reason)
      end
    end
end
