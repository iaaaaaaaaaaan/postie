class Delivery < ApplicationRecord
  belongs_to :event
  belongs_to :connection

  enum :status, %w[ pending delivered skipped failed ].index_by(&:itself)

  def deliver
    case connection.destination.deliver(event, connection.template)
    in Destination::Delivered
      update!(status: :delivered, delivered_at: Time.current)
    in Destination::Skipped
      update!(status: :skipped)
    in Destination::Rejected(reason:)
      update!(status: :failed, last_error: reason)
    end
  end
end
