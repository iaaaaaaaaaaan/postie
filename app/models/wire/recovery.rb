# A cause that is settled, as long as that is news: something went through since.
class Wire::Recovery < Data.define(:cause, :arrived)
  NEWS_FOR = 10.minutes
  SHOWN = 3

  def self.all(problems)
    failing = problems.map(&:target)
    causes = Cause.settled.where(settled_at: NEWS_FOR.ago..).order(settled_at: :desc).includes(:destination, connection: %i[ source destination ]).limit(20)
    causes = causes.reject { it.target.in?(failing) }.uniq(&:target)
    arrived = Delivery.delivered.where(cause: causes).group(:cause_id).count

    causes.map { new(cause: it, arrived: arrived.fetch(it.id, 0)) }.select { it.arrived.positive? || it.cause.outage? }.first(SHOWN)
  end
end
