# Keeps what the message of a connection was each time that a person saved it, the one that it sends now included.
module Connection::History
  extend ActiveSupport::Concern

  KEPT = 20

  included do
    has_many :versions, -> { newest_first }

    after_save :keep_version, if: -> { saved_change_to_transform? || saved_change_to_destination_id? }
  end

  private
    # The save holds the lock of the connection, so two at once come one after the other.
    def keep_version
      last = versions.reset.first
      return if last&.kind == destination.kind && last.transform == transform

      versions.create!(kind: destination.kind, transform:, user: Current.user)
      versions.offset(KEPT).delete_all
      versions.reset
    end
end
