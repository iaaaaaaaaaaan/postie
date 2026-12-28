# A cause that is settled, as long as that is news: something went through a short time ago. What failed can also expire, or a
# person lets go of it, and then what arrived before can be weeks old. An outage that nothing failed for is `back` when it
# ended as its destination answered again. It also ends when what failed for it went with its connection. Once something there
# fails again, or has to wait, that is the news.
class Wire::Recovery < Data.define(:cause, :arrived, :back)
  NEWS_FOR = 10.minutes
  SHOWN = 3

  def self.all(project, problems, healths = [])
    failing = [ *problems.map(&:target), *healths.select { it.state.in?(%i[ failing down retrying throttled ]) }.map { it.connection.destination } ]
    lately = (NEWS_FOR.ago..)
    arrival = Delivery.delivered.where("deliveries.cause_id = causes.id").where(delivered_at: lately)
    news = Cause.where(answered_at: lately).or(Cause.where(arrival.arel.exists))
    causes = project.causes.settled.where(settled_at: lately).and(news)
      .order(settled_at: :desc).includes(:destination, connection: %i[ source destination ]).limit(20).select { it.place&.staying? }
    causes = causes.reject { it.target.in?(failing) }.uniq(&:target)
    counts = Delivery.where(cause: causes).group(:cause_id, :status).count

    causes.map { |cause| new(cause:, arrived: counts.fetch([ cause.id, "delivered" ], 0), back: cause.answered_at? && counts.keys.none? { it.first == cause.id }) }
      .select { it.arrived.positive? || it.back }.first(SHOWN)
  end

  # Whether this delivery is all that arrived.
  def only?(delivery) = arrived == 1 && delivery.delivered? && delivery.cause_id == cause.id
end
