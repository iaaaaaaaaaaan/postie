class Current < ActiveSupport::CurrentAttributes
  attribute :session, :time_limit, :actor
  delegate :user, to: :session, allow_nil: true

  # Who changes the setup now, for the change log: a User, or the name of a program. Nobody else asks, so a request that
  # knows the person without a session says so itself.
  def actor
    super || user || "postie"
  end

  # The one that db/seeds.rb makes.
  def project
    Project.first
  end

  def actor_name
    actor.is_a?(User) ? actor.name_in_log : actor
  end
end
