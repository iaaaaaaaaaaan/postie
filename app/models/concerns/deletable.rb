# For everybody who looks, a deleted thing is gone at once. For postie, it works as before until the time for an undo is
# over, so an undo has lost nothing. Then it is gone for good.
module Deletable
  extend ActiveSupport::Concern

  TIME_TO_TAKE_BACK = 30.seconds

  included do
    after_commit -> { OpenPages.refresh { project } }
  end

  class_methods do
    def staying
      where(deletes_at: nil)
    end

    def working
      where.not(id: due)
    end

    def due
      where(deletes_at: ..Time.current)
    end
  end

  def self.finish_deletions
    one_run_at_a_time do
      [ Source, Destination, Connection ].each { |kind| kind.due.find_each(&:finish_deletion) }
    end
  end

  # A second run beside a long one would take a thread from the messages. The system lets go of the lock when a process
  # ends, however it ends.
  def self.one_run_at_a_time
    Rails.root.join("#{ApplicationRecord.connection_db_config.database}.deletions").open("w") do |file|
      yield if file.flock(File::LOCK_EX | File::LOCK_NB)
    end
  end
  private_class_method :one_run_at_a_time

  def staying?
    deletes_at.nil?
  end

  def due?
    deletes_at.present? && deletes_at.past?
  end

  def delete_later
    with_lock do
      update_attribute :deletes_at, TIME_TO_TAKE_BACK.from_now if deletes_at.nil?
    end
  end

  # What there can be much of goes first, in batches. When postie stops in between, the next run goes on.
  def finish_deletion
    if with_lock { due? }
      belongings.each(&:delete_in_batches)
      # These go with their place, and people still have to hear that they are over.
      LostField.finish LostField.where.not(connection: Connection.working)
      Cause.settle
      Cause.alert
      destroy!
    end
  end

  # What there can be much of.
  def belongings
    []
  end

  # The connections that go when it goes.
  def goes_along
    []
  end

  private
    # What goes along has no line of its own in the change log.
    def change_details
      if deleted_now?
        super.merge("connections" => goes_along.map(&:name))
      else
        super
      end
    end

    def deleted_now?
      saved_change_to_deletes_at? && deletes_at?
    end
end
