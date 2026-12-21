# What a page that counts down asks, each second until postie is late for a while: how long a deletion has left, or that it is over. A page knows only what
# was true when it was drawn, and Back shows it again as it was, so it cannot count on its own.
class Changes::DeletionsController < ApplicationController
  def show
    deletes_at = Change.where(id: params[:change_id]).pick(:deletes_at)

    render json: { seconds: deletes_at && [ (deletes_at - Time.current).ceil, 0 ].max }
  end
end
