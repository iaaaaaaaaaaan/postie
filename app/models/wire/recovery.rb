# A cause that is settled, as long as that is news: something went through since. An outage that nothing failed for is
# `back` when it ended as its destination answered again. It also ends when what failed for it went with its connection.
class Wire::Recovery < Data.define(:cause, :arrived, :back)
  NEWS_FOR = 10.minutes
  SHOWN = 3

  def self.all(problems)
    failing = problems.map(&:target)
    causes = Cause.settled.where(settled_at: NEWS_FOR.ago..).order(settled_at: :desc).includes(:destination, connection: %i[ source destination ]).limit(20)
    causes = causes.reject { it.target.in?(failing) }.uniq(&:target)
    counts = Delivery.where(cause: causes).group(:cause_id, :status).count

    causes.map { |cause| new(cause:, arrived: counts.fetch([ cause.id, "delivered" ], 0), back: cause.answered_at? && counts.keys.none? { it.first == cause.id }) }
      .select { it.arrived.positive? || it.back }.first(SHOWN)
  end
end
