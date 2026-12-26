class Current < ActiveSupport::CurrentAttributes
  attribute :session, :time_limit, :actor, :undoing, :open_changes
  delegate :user, to: :session, allow_nil: true

  # Who changes the setup now, for the change log: a User, or the name of a program. Nobody else asks, so a request that
  # knows the person without a session says so itself.
  def actor
    super || user || Change::POSTIE
  end
end
