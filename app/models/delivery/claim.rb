# A delivery belongs to one job while its message is on its way, and no transaction is open meanwhile. For as long, it
# holds a place at its destination. When a job stops in between, both are free once the time is over.
module Delivery::Claim
  extend ActiveSupport::Concern

  # Longer than a try takes: its transform, its request, 15 seconds for all that is around them, and a clock that
  # jumps a minute ahead meanwhile. Else another job sends the message too.
  CLAIMED_FOR = Transform::Engine::DEADLINE.seconds + Deadline::LIMIT + 15.seconds + 1.minute

  included do
    scope :claimed, -> { where.not(claimed_until: ..Time.current) }
    scope :unclaimed, -> { where(claimed_until: [ nil, ..Time.current ]) }
  end

  def claimed?
    claimed_until.present? && claimed_until.future?
  end

  # Nil while another large event is on its way, because the memory that README.md asks for holds one.
  def claim
    unless large? && Delivery.claimed.large.exists?
      tap { update_columns(claimed_until: CLAIMED_FOR.from_now) }
    end
  end

  private
    # The claim ends whatever happens in the block.
    def in_claim
      yield
    ensure
      let_go
      ApplicationRecord.drop_buffers if large?
    end

    # The block writes what came of it, together with the end of the claim. It does not run when the delivery is
    # deleted by then, or when the time was over and another job has it.
    def finish
      transaction { yield if let_go }
    end

    # Whether it was still claimed by this job.
    def let_go
      Delivery.where(id:, claimed_until:).update_all(claimed_until: nil).positive?
    end
end
