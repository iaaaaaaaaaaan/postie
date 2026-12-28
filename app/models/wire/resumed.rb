# A connection that somebody resumed a short time ago and that does well since. While it was paused it was a row of the wire,
# and what comes of a press shows there.
class Wire::Resumed < Data.define(:health, :at)
  delegate :connection, to: :health

  def self.all(project, healths)
    news = project.change_log.where(subject_type: "Connection", created_at: Wire::Recovery::NEWS_FOR.ago..)
    resumed = news.select(&:resumed?).to_h { |change| [ change.subject_id, change.created_at ] }

    healths.reject(&:needy?).filter_map { new(it, resumed[it.connection.id]) if resumed.key?(it.connection.id) }
  end
end
