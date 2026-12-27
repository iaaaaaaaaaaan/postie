# A delivery belongs to one job while its message is on its way, and no transaction is open meanwhile. The job claims
# it, sends it, and keeps what came of it. When a job stops in between, another one can claim it once the time is over.
module Delivery::Claim
  extend ActiveSupport::Concern

  # Longer than a transform and a request take together.
  CLAIMED_FOR = Deadline::LIMIT * 2

  # Linux and macOS let go of the lock on this file when a process ends, however it ends. The file is beside the
  # databases, so that containers which share those share it too.
  LARGE_TURN = Rails.root.join("storage/large_delivery.lock")

  included do
    scope :unclaimed, -> { where(claimed_until: [ nil, ..Time.current ]) }
  end

  private
    # Runs the block when the delivery is still among these, and no other job has it.
    def claim_from(deliveries)
      in_large_turn do
        claimed = deliveries.unclaimed.where(id:).update_all(claimed_until: CLAIMED_FOR.from_now)
        next if claimed.zero?

        begin
          reload
          yield
        ensure
          let_go
        end
      end
    end

    # The block writes what came of it, together with the end of the claim. It does not run when the delivery is deleted
    # by then, or when the time was over and another job has it.
    def finish
      transaction { yield if let_go }
    end

    # Whether it was still claimed by this job.
    def let_go
      Delivery.where(id:, claimed_until:).update_all(claimed_until: nil).positive?
    end

    # One large event at a time, so that the memory that README.md asks for holds it.
    def in_large_turn
      return yield unless Transform.large?(event_bytes)

      LARGE_TURN.open("w") do |file|
        file.flock(File::LOCK_EX)
        yield
      end
    end
end
