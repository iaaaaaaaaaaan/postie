class Causes::ChecksController < ApplicationController
  # The row says what becomes of it, so only a check that cannot start needs a word. Until when a destination has to wait
  # is in the row too, because a flash takes only text.
  def create
    cause = Current.project.causes.find(params[:cause_id])
    obstacle = cause.check(by: Current.user)

    alert = obstacle == :throttled ? "#{cause.target.name} asked postie to wait." : (helpers.obstacle_in_words(cause, obstacle) if obstacle)

    redirect_back_or_to wire_path, status: :see_other, alert:
  end
end
