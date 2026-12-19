class Causes::ChecksController < ApplicationController
  # The card says what becomes of it, so only a check that cannot start needs a word.
  def create
    cause = Cause.find(params[:cause_id])
    obstacle = cause.check(by: Current.user)

    redirect_to root_path, status: :see_other, alert: (helpers.obstacle_in_words(cause, obstacle) if obstacle)
  end
end
